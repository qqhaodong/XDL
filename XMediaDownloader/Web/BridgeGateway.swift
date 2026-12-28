import Foundation
import WebKit

@MainActor
public protocol BridgeActionDelegate: AnyObject {
    func handleDownloadTapped(params: [String: Any])
    func handleVideoTapped(params: [String: Any])
    func handleImageTapped(params: [String: Any])
    func handleRouteChanged(params: [String: Any], source: WebContainerKind)
    func handleOpenExternal(urlString: String)
    func handleExternalProtocol(urlString: String)
    func handleSessionSuspect(reason: String, source: WebContainerKind)
    func handleAnchorReport(params: [String: Any], source: WebContainerKind)
    func handleFirstScreenReady(params: [String: Any], source: WebContainerKind)
    func handleFullscreenBlocked(params: [String: Any], source: WebContainerKind)
    func handleNativeToast(_ message: String)
}

@MainActor
public final class BridgeGateway: NSObject, WKScriptMessageHandlerWithReply {
    public weak var delegate: (any BridgeActionDelegate)?
    public weak var box: WebBox?
    public let sourceKind: WebContainerKind

    private var downloadTapTimes: [Date] = []
    private var lastMediaTapTime: [String: TimeInterval] = [:]
    private var snapshotLogBudget = 30

    public init(sourceKind: WebContainerKind) {
        self.sourceKind = sourceKind
        super.init()
    }

    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        // Defense 1: origin & main-frame check from native frameInfo (never trust JS self-reported origin)
        let url = message.frameInfo.request.url ?? message.webView?.url
        guard message.frameInfo.isMainFrame, TweetURLNormalizer.isTrustedXHost(url?.host), (url?.scheme ?? "https") == "https" else {
            DiagnosticsKit.shared.log("bridge", "拦截非可信来源调用 host=\(url?.host ?? "nil") main=\(message.frameInfo.isMainFrame)")
            replyHandler(BridgeValidator.envelopeError(code: "BRIDGE_FORBIDDEN_ORIGIN", message: "Origin not allowed"), nil)
            return
        }

        switch BridgeValidator.validateEnvelope(message.body) {
        case .failure(let reject):
            let code: String
            let msg: String
            switch reject {
            case .forbiddenOrigin(let m): code = "BRIDGE_FORBIDDEN_ORIGIN"; msg = m
            case .forbiddenMethod(let m): code = "FORBIDDEN_METHOD"; msg = m
            case .invalidParams(let m): code = "INVALID_PARAMS"; msg = m
            }
            let mName = ((message.body as? [String: Any])?["method"] as? String) ?? "unknown"
            DiagnosticsKit.shared.log("bridge", "桥校验拒绝 method=\(mName) code=\(code) reason=\(msg)")
            replyHandler(BridgeValidator.envelopeError(code: code, message: msg), nil)
            return

        case .success(let env):
            let method = env.method
            let p = env.params
            // Dynamic delegate resolution: fixes resident Home/Search WebViews created before router.start() sets actionDelegate
            let activeDelegate = self.delegate ?? self.box?.manager?.actionDelegate ?? WebContainerManager.shared.actionDelegate
            if method.hasPrefix("media.") {
                DiagnosticsKit.shared.log("bridge", "收到桥调用 \(method) hasDelegate=\(activeDelegate != nil)")
            }

            switch method {
            case "media.downloadTapped":
                // Rate limit: 4 per rolling second
                let now = Date()
                downloadTapTimes.removeAll { now.timeIntervalSince($0) > 1.0 }
                guard downloadTapTimes.count < AppConstants.downloadTappedRatePerSec else {
                    DiagnosticsKit.shared.log("bridge", "downloadTapped 触发频控被丢弃")
                    replyHandler(BridgeValidator.envelopeOK(["accepted": false, "reason": "rate_limited"]), nil)
                    return
                }
                downloadTapTimes.append(now)
                activeDelegate?.handleDownloadTapped(params: p)
                replyHandler(BridgeValidator.envelopeOK(["accepted": true]), nil)

            case "media.downloadBtnStateRequest":
                let ids = (p["tweetIds"] as? [String]) ?? []
                let nonCompleted = DownloadDB.shared.nonCompletedTweetIds()
                let active = ids.filter { nonCompleted.contains($0) }
                replyHandler(BridgeValidator.envelopeOK(["queueActiveTweetIds": active]), nil)

            case "media.videoTapped", "media.imageTapped":
                let key = method + "_" + ((p["tweetId"] as? String) ?? "") + "_\(p["videoIndex"] ?? p["tappedIndex"] ?? 0)"
                let nowSec = Date().timeIntervalSince1970 * 1000
                if let last = lastMediaTapTime[key], nowSec - last < Double(AppConstants.mediaTapDedupeWindowMs) {
                    replyHandler(BridgeValidator.envelopeOK(["deduped": true]), nil)
                    return
                }
                lastMediaTapTime[key] = nowSec
                if method == "media.videoTapped" { activeDelegate?.handleVideoTapped(params: p) }
                else { activeDelegate?.handleImageTapped(params: p) }
                replyHandler(BridgeValidator.envelopeOK(["accepted": true]), nil)

            case "media.fullscreenBlocked":
                DiagnosticsKit.shared.log("bridge", "已拦截网页全屏 API: \(p["method"] ?? "")")
                activeDelegate?.handleFullscreenBlocked(params: p, source: sourceKind)
                replyHandler(BridgeValidator.envelopeOK(["blocked": true]), nil)

            case "nav.routeChanged":
                if let url = p["url"] as? String, url.count > AppConstants.tweetUrlMaxChars {
                    replyHandler(BridgeValidator.envelopeError(code: "INVALID_PARAMS", message: "url 过长"), nil)
                    return
                }
                activeDelegate?.handleRouteChanged(params: p, source: sourceKind)
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            case "nav.openExternal":
                if let u = p["url"] as? String, u.count <= AppConstants.tweetUrlMaxChars {
                    activeDelegate?.handleOpenExternal(urlString: u)
                }
                replyHandler(BridgeValidator.envelopeOK(["opened": true]), nil)

            case "nav.externalProtocol":
                if let u = p["url"] as? String, u.count <= 512 {
                    activeDelegate?.handleExternalProtocol(urlString: u)
                }
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            case "nav.sessionSuspect":
                activeDelegate?.handleSessionSuspect(reason: (p["reason"] as? String) ?? "unknown", source: sourceKind)
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            case "nav.anchorReport":
                activeDelegate?.handleAnchorReport(params: p, source: sourceKind)
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            case "snapshot.record":
                if let meta = p["meta"] as? [String: Any],
                   let transferId = p["transferId"] as? String,
                   let seq = (p["seq"] as? NSNumber)?.intValue,
                   let total = (p["totalChunks"] as? NSNumber)?.intValue,
                   let bodyChunk = p["bodyChunk"] as? String {
                    SnapshotStore.shared.recordChunk(meta: meta, transferId: transferId, seq: seq, totalChunks: total, bodyChunk: bodyChunk)
                    if snapshotLogBudget > 0 {
                        snapshotLogBudget -= 1
                        DiagnosticsKit.shared.log("bridge", "snapshot.record op=\(meta["operationName"] ?? "") ck=\(meta["contextKey"] ?? "") seq=\(seq + 1)/\(total) chunkChars=\(bodyChunk.count)")
                    }
                } else {
                    DiagnosticsKit.shared.log("bridge", "snapshot.record 参数结构不匹配 keys=\(Array(p.keys))")
                }
                replyHandler(BridgeValidator.envelopeOK(["received": true]), nil)

            case "snapshot.lookup":
                // The cold-start script can run again before the new Explore document finishes.
                if sourceKind == .search, box?.isReplayMode == false {
                    replyHandler(BridgeValidator.envelopeOK(["hit": false]), nil)
                    return
                }
                let ck = (p["contextKey"] as? String) ?? "home:foryou"
                let op = (p["operationName"] as? String) ?? ""
                let biz = (p["bizParamsCanonical"] as? String) ?? "{}"
                let cursor = (p["cursor"] as? String) ?? ""
                // Multi-page merged first page: if replay anchor lies beyond page 1, pre-merge cursor-chain pages (§6.6)
                let targetBox = self.box
                if cursor.isEmpty, let b = targetBox, b.isReplayMode, let anchor = b.replayAnchor, !anchor.tweetId.isEmpty {
                    if b.mergedReplayFirstBody == nil {
                        b.mergedReplayFirstBody = SnapshotStore.shared.buildMergedReplayFirstPage(
                            contextKey: ck, operationName: op, bizParamsCanonical: biz, anchorTweetId: anchor.tweetId, maxPages: 8
                        )
                    }
                    if let m = b.mergedReplayFirstBody {
                        let data = SnapshotStore.shared.makeLookupPayload(bodyStr: m.body, fetchedAt: m.fetchedAt, nextCursor: m.nextCursor, byteSize: m.byteSize)
                        DiagnosticsKit.shared.log("bridge", "snapshot.lookup 多页预拼接首屏 op=\(op) ck=\(ck) bytes=\(m.body.utf8.count)")
                        replyHandler(BridgeValidator.envelopeOK(data), nil)
                        return
                    }
                }
                let data = SnapshotStore.shared.lookup(contextKey: ck, operationName: op, bizParamsCanonical: biz, cursor: cursor)
                if snapshotLogBudget > 0 {
                    snapshotLogBudget -= 1
                    DiagnosticsKit.shared.log("bridge", "snapshot.lookup op=\(op) ck=\(ck) hit=\(data["hit"] ?? false)")
                }
                replyHandler(BridgeValidator.envelopeOK(data), nil)

            case "snapshot.readChunk":
                let tid = (p["transferId"] as? String) ?? ""
                let seq = (p["seq"] as? NSNumber)?.intValue ?? -1
                if let chunk = SnapshotStore.shared.readChunk(transferId: tid, seq: seq) {
                    replyHandler(BridgeValidator.envelopeOK(chunk), nil)
                } else {
                    replyHandler(BridgeValidator.envelopeError(code: "CHUNK_NOT_FOUND", message: "分片句柄不存在或已过期"), nil)
                }

            case "snapshot.pageReplayed":
                SnapshotStore.shared.pageReplayed(
                    contextKey: (p["contextKey"] as? String) ?? box?.contextKey ?? "home:foryou",
                    operationName: (p["operationName"] as? String) ?? "",
                    cursor: (p["cursor"] as? String) ?? ""
                )
                DiagnosticsKit.shared.log("snapshot", "快照回放命中并已消费一页 op=\(p["operationName"] ?? "") cursor空=\((p["cursor"] as? String ?? "").isEmpty)")
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            case "snapshot.markFirstScreenReady":
                activeDelegate?.handleFirstScreenReady(params: p, source: sourceKind)
                replyHandler(BridgeValidator.envelopeOK(["ok": true]), nil)

            default:
                replyHandler(BridgeValidator.envelopeError(code: "FORBIDDEN_METHOD", message: "未实现桥方法"), nil)
            }
        }
    }
}
