import Foundation

public enum BridgeReject: Error, Equatable {
    case forbiddenOrigin(String)
    case forbiddenMethod(String)
    case invalidParams(String)
}

public enum BridgeValidator {
    public static let allowedMethods: Set<String> = [
        "media.downloadTapped",
        "media.downloadBtnStateRequest",
        "media.videoTapped",
        "media.imageTapped",
        "media.fullscreenBlocked",
        "nav.routeChanged",
        "nav.openExternal",
        "nav.sessionSuspect",
        "nav.externalProtocol",
        "nav.anchorReport",
        "snapshot.record",
        "snapshot.lookup",
        "snapshot.readChunk",
        "snapshot.pageReplayed",
        "snapshot.markFirstScreenReady"
    ]

    public static func isAllowedOrigin(url: URL?, isMainFrame: Bool) -> Bool {
        guard isMainFrame, let url = url, url.scheme?.lowercased() == "https" else { return false }
        return TweetURLNormalizer.isTrustedXHost(url.host)
    }

    public static func validateEnvelope(_ body: Any) -> Result<(method: String, params: [String: Any]), BridgeReject> {
        guard let dict = body as? [String: Any] else {
            return .failure(.invalidParams("桥消息必须是 JSON 对象"))
        }
        guard let method = dict["method"] as? String, allowedMethods.contains(method) else {
            return .failure(.forbiddenMethod("桥方法不在白名单"))
        }
        let params = dict["params"] as? [String: Any] ?? [:]
        if let err = validateParams(method: method, params: params) {
            return .failure(.invalidParams(err))
        }
        return .success((method, params))
    }

    public static func validateParams(method: String, params: [String: Any]) -> String? {
        if let url = params["tweetUrl"] as? String, url.count > AppConstants.tweetUrlMaxChars {
            return "tweetUrl 超长"
        }
        if let tid = params["tweetId"] as? String {
            if !tid.isEmpty && (tid.count > AppConstants.tweetIdMaxDigits || tid.range(of: #"^\d+$"#, options: .regularExpression) == nil) {
                return "tweetId 格式不合法"
            }
        }
        if let items = params["items"] as? [Any], items.count > AppConstants.itemsArrayMaxCount {
            return "items 数量超限"
        }
        if let imgs = params["images"] as? [Any], imgs.count > AppConstants.itemsArrayMaxCount {
            return "images 数量超限"
        }
        if let tid = params["transferId"] as? String {
            guard tid.count >= 3, tid.count <= 80,
                  tid.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) != nil else {
                return "transferId 含非法字符"
            }
        }
        switch method {
        case "media.videoTapped":
            if let vi = (params["videoIndex"] as? NSNumber)?.intValue, vi < 1 { return "videoIndex 必须 >= 1" }
        case "media.imageTapped":
            if let ti = (params["tappedIndex"] as? NSNumber)?.intValue, ti < 0 { return "tappedIndex 必须 >= 0" }
        case "snapshot.record":
            if let chunk = params["bodyChunk"] as? String, chunk.count > AppConstants.recordChunkSchemaMaxChars {
                return "bodyChunk 超过长度上限"
            }
            guard let tid = params["transferId"] as? String, tid.count <= 80,
                  tid.range(of: #"^[A-Za-z0-9_]+$"#, options: .regularExpression) != nil else {
                return "transferId 非法"
            }
            if let total = (params["totalChunks"] as? NSNumber)?.intValue, total < 1 || total > AppConstants.maxChunksPerTransfer {
                return "totalChunks 超限"
            }
        case "snapshot.readChunk":
            guard let tid = params["transferId"] as? String, !tid.isEmpty, tid.count <= 80 else { return "transferId 非法" }
            if let seq = (params["seq"] as? NSNumber)?.intValue, seq < 0 || seq >= AppConstants.maxChunksPerTransfer {
                return "seq 越界"
            }
        case "snapshot.lookup":
            if let ck = params["contextKey"] as? String, ck.count > 240 { return "contextKey 过长" }
        default:
            break
        }
        return nil
    }

    public static func envelopeOK(_ data: [String: Any]) -> [String: Any] {
        return ["ok": true, "data": data]
    }

    public static func envelopeError(code: String, message: String) -> [String: Any] {
        return ["ok": false, "error": ["code": code, "message": message]]
    }
}

