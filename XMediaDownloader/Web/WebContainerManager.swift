import Foundation
import UIKit
import WebKit

public enum WebContainerKind: String, Equatable {
    case home, search, login, notifications, external

    public var sessionTabId: String? {
        switch self {
        case .home: return "home"
        case .search: return "explore"
        default: return nil
        }
    }

    public var defaultTitle: String {
        switch self {
        case .home: return "推文"
        case .search: return "搜索"
        case .login: return "登录 X"
        case .notifications: return "通知"
        case .external: return "外部链接"
        }
    }
}

/// Holds one WKWebView instance. Residency is controlled by WebContainerManager (never recreated by SwiftUI re-render).
@MainActor
public final class WebBox: NSObject {
    public let id = UUID().uuidString
    public let kind: WebContainerKind
    public let webView: WKWebView
    public let rootURL: URL
    public let bridge: BridgeGateway?
    public let isResident: Bool

    public var currentURLString: String = ""
    public var canGoBack: Bool = false
    public var pageTitle: String = ""
    public var isLoading: Bool = false
    public var contextKey: String
    public var originTab: String = "home"
    public var anchorTweetId: String = ""
    public var anchorOffsetY: Double = 0
    public var scrollTop: Double = 0
    public var updatedAtMs: Int64 = 0

    public var isReplayMode: Bool = false
    public var replayContextKey: String = ""
    public var replayAnchor: (tweetId: String, offsetY: Double, scrollTop: Double)?
    public var mergedReplayFirstBody: (body: String, nextCursor: String?, fetchedAt: Int64, byteSize: Int)?
    public var replayAnchorRestored: Bool = false
    public var replayPrepareTimeoutWorkItem: DispatchWorkItem?
    public var isManualRefreshing: Bool = false
    public var manualRefreshTimeoutWorkItem: DispatchWorkItem?

    var observers: [NSKeyValueObservation] = []
    weak var manager: WebContainerManager?

    init(kind: WebContainerKind, webView: WKWebView, rootURL: URL, bridge: BridgeGateway?, isResident: Bool, manager: WebContainerManager) {
        self.kind = kind
        self.webView = webView
        self.rootURL = rootURL
        self.bridge = bridge
        self.isResident = isResident
        self.manager = manager
        self.contextKey = (kind == .home) ? "home:foryou" : (kind == .search ? "explore:default" : kind.rawValue)
        self.currentURLString = rootURL.absoluteString
        self.pageTitle = kind.defaultTitle
        super.init()
        self.webView.navigationDelegate = manager
        self.webView.uiDelegate = manager
        installKVO()
    }

    private func installKVO() {
        observers.append(webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let u = wv.url?.absoluteString { self.currentURLString = u }
                self.manager?.boxStateChanged(self)
            }
        })
        observers.append(webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.canGoBack = wv.canGoBack
                self.webView.allowsBackForwardNavigationGestures = wv.canGoBack
                self.manager?.boxStateChanged(self)
            }
        })
        observers.append(webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pageTitle = wv.title ?? self.kind.defaultTitle
                self.manager?.boxStateChanged(self)
            }
        })
        observers.append(webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoading = wv.isLoading
                self.manager?.boxStateChanged(self)
            }
        })
    }

    func detachAndDestroy() {
        observers.forEach { $0.invalidate() }
        observers.removeAll()
        if bridge != nil {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: AppConstants.bridgeHandlerName, contentWorld: .page)
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    deinit {
        observers.forEach { $0.invalidate() }
    }

    public var displayTitle: String {
        switch kind {
        case .home:
            if contextKey.hasPrefix("detail:") { return "推文详情" }
            if contextKey.hasPrefix("home:following") { return "正在关注" }
            return "推文"
        case .search:
            if contextKey.hasPrefix("search:") { return "搜索结果" }
            return "搜索"
        case .notifications: return "通知"
        case .login: return "登录 X"
        case .external:
            if let u = URL(string: currentURLString), let h = u.host { return h }
            return "外部链接"
        }
    }

    public var domainBadge: String? {
        guard kind == .external, let u = URL(string: currentURLString), let h = u.host else { return nil }
        return h
    }

    public func goBackInWeb() {
        if webView.canGoBack {
            webView.goBack() // Strictly history back — never loadUrl(root) or reload
        }
    }

    public func goBackOrPopExternal() -> Bool {
        if webView.canGoBack {
            webView.goBack()
            return true
        }
        return false
    }

    public func openInSystemBrowser() {
        guard let u = URL(string: currentURLString) else { return }
        UIApplication.shared.open(u, options: [:])
    }
}

/// Central manager of resident WebViews (Home & Search) and temporary ones (Login P-05, Notifications P-07, External P-08).
@MainActor
public final class WebContainerManager: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    public static let shared = WebContainerManager()

    public weak var actionDelegate: (any BridgeActionDelegate)? {
        didSet {
            homeBox?.bridge?.delegate = actionDelegate
            searchBox?.bridge?.delegate = actionDelegate
            for b in temporaryBoxes { b.bridge?.delegate = actionDelegate }
        }
    }

    @Published public private(set) var homeBox: WebBox?
    @Published public private(set) var searchBox: WebBox?
    @Published public private(set) var temporaryBoxes: [WebBox] = []
    @Published public var stateTick: Int = 0

    private var boxesByObject: [ObjectIdentifier: WebBox] = [:]
    private var restorePreparedForResident = Set<String>()
    private let sessionDB: SQLiteDatabase = DownloadDB.shared.db
    private var cookieSyncTask: Task<Void, Never>?
    private var lastBackgroundCaptureAt: TimeInterval = 0

    private override init() {
        super.init()
    }

    public func boxStateChanged(_ box: WebBox) {
        stateTick &+= 1
    }

    public func activeBusinessWebViewsSnapshot() -> [WKWebView] {
        var list: [WKWebView] = []
        if let h = homeBox { list.append(h.webView) }
        if let s = searchBox { list.append(s.webView) }
        for t in temporaryBoxes where t.kind != .external {
            list.append(t.webView)
        }
        return list
    }

    public func box(for webView: WKWebView) -> WebBox? {
        return boxesByObject[ObjectIdentifier(webView)]
    }

    /// Resident Home/Search WebView: created once per App lifetime, never destroyed on tab switch.
    public func ensureResidentBox(for kind: WebContainerKind) -> WebBox {
        if kind == .home, let b = homeBox { return b }
        if kind == .search, let b = searchBox { return b }

        let root = URL(string: kind == .home ? AppConstants.homeRoot : AppConstants.exploreRoot)!
        let bridge = BridgeGateway(sourceKind: kind)
        bridge.delegate = actionDelegate
        bridge.box = nil

        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let ucc = WKUserContentController()
        config.userContentController = ucc

        // Register business scripts in PAGE world at document start (fetch/XHR hooks see X's own fetch)
        let bundle = ScriptPack.businessBundle
        ucc.addUserScript(WKUserScript(
            source: bundle,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))

        let box = WebBox(kind: kind, webView: WKWebView(frame: .zero, configuration: config), rootURL: root, bridge: bridge, isResident: true, manager: self)
        bridge.box = box

        ucc.addScriptMessageHandler(bridge, contentWorld: .page, name: AppConstants.bridgeHandlerName)
        box.webView.allowsBackForwardNavigationGestures = true
        box.webView.backgroundColor = UIColor.systemBackground
        box.webView.isOpaque = true
#if DEBUG
        if #available(iOS 16.4, *) {
            // Keep Safari Web Inspector available in development builds only.
            box.webView.isInspectable = true
        }
#endif

        boxesByObject[ObjectIdentifier(box.webView)] = box
        if kind == .home { homeBox = box } else { searchBox = box }
        return box
    }

    /// Temporary isolated containers for P-05 Login / P-07 Notifications / P-08 External.
    /// P-08 has NO bridge at all and nonPersistent dataStore (hard isolation, AC-31).
    public func makeTemporaryBox(kind: WebContainerKind, url: URL) -> WebBox {
        let isExternal = (kind == .external)
        let bridge = isExternal ? nil : BridgeGateway(sourceKind: kind)
        bridge?.delegate = actionDelegate

        let config = WKWebViewConfiguration()
        config.websiteDataStore = isExternal ? WKWebsiteDataStore.nonPersistent() : WKWebsiteDataStore.default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        let ucc = WKUserContentController()
        config.userContentController = ucc

        if kind == .login {
            // P-05 login container: login-only bridge (no download buttons / media scripts injected)
            ucc.addUserScript(WKUserScript(source: ScriptPack.loginOnlyBundle, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        } else if !isExternal {
            ucc.addUserScript(WKUserScript(source: ScriptPack.businessBundle, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }

        if let bridge {
            ucc.addScriptMessageHandler(bridge, contentWorld: .page, name: AppConstants.bridgeHandlerName)
        }

        let box = WebBox(kind: kind, webView: WKWebView(frame: .zero, configuration: config), rootURL: url, bridge: bridge, isResident: false, manager: self)
        bridge?.box = box
        box.webView.allowsBackForwardNavigationGestures = true
#if DEBUG
        if #available(iOS 16.4, *) {
            // Keep Safari Web Inspector available in development builds only.
            box.webView.isInspectable = true
        }
#endif
        boxesByObject[ObjectIdentifier(box.webView)] = box
        temporaryBoxes.append(box)
        return box
    }

    public func destroyTemporaryBox(id: String) {
        guard let idx = temporaryBoxes.firstIndex(where: { $0.id == id }) else { return }
        let box = temporaryBoxes.remove(at: idx)
        boxesByObject.removeValue(forKey: ObjectIdentifier(box.webView))
        box.detachAndDestroy()
    }

    /// Cold-start flow: restore Keychain cookies into WebKit, then prepare session/snapshot state, then load URL once.
    public func initialLoadIfNeeded(box: WebBox) async {
        let markerKey = "loaded_once_\(box.kind.rawValue)"
        if box.webView.url != nil { return }
        guard !restorePreparedForResident.contains(markerKey) else { return }
        restorePreparedForResident.insert(markerKey)

        await SessionManager.shared.restoreCookiesFromVaultIfNeeded()

        guard box.kind == .home || box.kind == .search else {
            box.webView.load(URLRequest(url: box.rootURL, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
            return
        }

        let restoredSession = restoreSessionStateForInitial(box: box)
        let urlToLoad: URL = URL(string: restoredSession.loadURL) ?? box.rootURL
        box.currentURLString = urlToLoad.absoluteString
        box.webView.load(URLRequest(url: urlToLoad, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
    }

    private struct SessionRestoreInfo {
        var loadURL: String
        var contextKey: String
        var anchorTweetId: String
        var anchorOffsetY: Double
        var scrollTop: Double
    }

    private func restoreSessionStateForInitial(box: WebBox) -> SessionRestoreInfo {
        let defaultTab = box.kind.sessionTabId ?? "home"
        typealias SessionRow = (lastUrl: String, anchorId: String, anchorY: Double, scrollY: Double, ctx: String, ownerId: String)
        let defaultCtx = box.kind == .home ? "home:foryou" : "explore:default"
        let rawRows: [SessionRow] = (try? sessionDB.query(
            "SELECT last_url, anchor_tweet_id, anchor_offset_y, scroll_top, snapshot_context_key, owner_user_id FROM web_session_state WHERE tab_id=?",
            bindings: [defaultTab]
        ) { s -> SessionRow in
            let c0 = SQLiteDatabase.text(s, 0)
            let c1 = SQLiteDatabase.optText(s, 1) ?? ""
            let c2 = SQLiteDatabase.optDouble(s, 2) ?? 0.0
            let c3 = SQLiteDatabase.optDouble(s, 3) ?? 0.0
            let c4 = SQLiteDatabase.optText(s, 4) ?? defaultCtx
            let c5 = SQLiteDatabase.text(s, 5)
            return (c0, c1, c2, c3, c4, c5)
        }) ?? []
        guard let row = rawRows.first else {
            return SessionRestoreInfo(loadURL: box.rootURL.absoluteString, contextKey: box.contextKey, anchorTweetId: "", anchorOffsetY: 0, scrollTop: 0)
        }

        let currentUserId = SnapshotStore.effectiveOwnerUserId()
        guard row.5 == currentUserId || (row.5.isEmpty && currentUserId == "local_account") else {
            return SessionRestoreInfo(loadURL: box.rootURL.absoluteString, contextKey: box.contextKey, anchorTweetId: "", anchorOffsetY: 0, scrollTop: 0)
        }

        // Use root timeline URL for timeline snapshot replay (SPA route inside container preserved via history.goBack afterwards when needed)
        let loadUrl: String
        if box.kind == .home {
            loadUrl = row.4.hasPrefix("home:following") ? AppConstants.homeRoot + "?following=1" : AppConstants.homeRoot
        } else {
            loadUrl = AppConstants.exploreRoot
        }

        // Normalize replay context to this tab's timeline context (never a stale detail:<id> left over from SPA routes)
        let cleanCtx: String
        if box.kind == .home {
            cleanCtx = row.4.hasPrefix("home:following") ? "home:following" : "home:foryou"
        } else {
            cleanCtx = row.4.hasPrefix("explore:") ? row.4 : defaultCtx
        }
        box.isReplayMode = true
        box.replayContextKey = cleanCtx
        box.contextKey = cleanCtx
        box.replayAnchor = (row.1, row.2, row.3)
        box.mergedReplayFirstBody = nil
        box.replayAnchorRestored = false

        // Inject replay flag AT DOCUMENT START BEFORE page JS runs -> zero race with first GraphQL fetch!
        let safeCtx = cleanCtx.replacingOccurrences(of: "'", with: "")
        let replayBootstrap = "window.__XDL__=window.__XDL__||{};if(window.__XDL__.setSnapshotReplay){window.__XDL__.setSnapshotReplay(true,'\(safeCtx)');}else{window.__XDL_BOOT_REPLAY__='\(safeCtx)';}"
        box.webView.configuration.userContentController.addUserScript(WKUserScript(
            source: "setTimeout(function(){ if(window.__XDL__ && window.__XDL__.setSnapshotReplay && '\(safeCtx)'.length>0) { window.__XDL__.setSnapshotReplay(true, '\(safeCtx)'); } },0);\(replayBootstrap)",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .page
        ))
        // Also ensure hook state turns on as soon as hook installs by wrapping via a small immediate script on next tick
        let enableScript = ScriptPack.enableSnapshotReplayJS(contextKey: cleanCtx)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak box] in
            guard let box, box.isReplayMode else { return }
            box.webView.evaluateJavaScript(enableScript, in: nil, in: .page, completionHandler: nil)
        }

        // Safety fallback: restore anchor if markFirstScreenReady hasn't fired yet within 3s
        let work = DispatchWorkItem { [weak self, weak box] in
            guard let self, let box, box.isReplayMode, !box.replayAnchorRestored else { return }
            self.restoreAnchorInBox(box)
        }
        box.replayPrepareTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(AppConstants.anchorRestoreTimeoutMs) / 1000.0, execute: work)

        return SessionRestoreInfo(loadURL: loadUrl, contextKey: cleanCtx, anchorTweetId: row.1, anchorOffsetY: row.2, scrollTop: row.3)
    }

    public func restoreAnchorInBox(_ box: WebBox) {
        guard let anchor = box.replayAnchor else { return }
        box.replayAnchorRestored = true
        let js = ScriptPack.restoreAnchorJS(anchorTweetId: anchor.tweetId, anchorOffsetY: anchor.offsetY, scrollTop: anchor.scrollTop)
        box.webView.evaluateJavaScript(js, in: nil, in: .page) { [weak self] result in
            switch result {
            case .success:
                Task { @MainActor [weak self] in self?.boxStateChanged(box) }
            case .failure(let err):
                DiagnosticsKit.shared.log("snapshot", "锚点恢复回调错误: \(err.localizedDescription)")
            }
        }
    }

    /// Manual one-tap refresh (AC-17 / AC-32): exits snapshot replay, fetches REAL network.
    public func manualRefresh(box: WebBox, onToast: @escaping (String) -> Void) {
        guard !box.isManualRefreshing else { return }
        box.isManualRefreshing = true
        box.isReplayMode = false
        box.mergedReplayFirstBody = nil
        box.replayPrepareTimeoutWorkItem?.cancel()
        stateTick &+= 1

        if box.kind == .search {
            // The current document can be a result, a detail, or Explore with an unfinished query.
            box.replayContextKey = ""
            box.replayAnchor = nil
            box.replayAnchorRestored = false
            box.currentURLString = box.rootURL.absoluteString
            box.contextKey = "explore:default"
            box.originTab = "explore"
            box.anchorTweetId = ""
            box.anchorOffsetY = 0
            box.scrollTop = 0
            saveSessionState(for: box, preservePreviousAnchor: false)
            box.webView.load(URLRequest(url: box.rootURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        } else {
            SnapshotStore.shared.clearProtectedLocks()
            let disableJS = ScriptPack.disableSnapshotReplayJS()
            box.webView.evaluateJavaScript(disableJS, in: nil, in: .page) { [weak self, weak box] _ in
                guard let self, let box else { return }
                Task { @MainActor in
                    box.webView.reload()
                    self.boxStateChanged(box)
                }
            }
        }

        let timeout = DispatchWorkItem { [weak self, weak box] in
            guard let self, let box, box.isManualRefreshing else { return }
            box.isManualRefreshing = false
            self.boxStateChanged(box)
            onToast(box.kind == .search ? "返回探索页超时，请重试" : "刷新超时，已保留当前浏览内容")
        }
        box.manualRefreshTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(AppConstants.manualRefreshTimeoutMs) / 1000.0, execute: timeout)
    }

    /// Capture live scroll anchor via JS then persist web_session_state + cookies (called on app backgrounding).
    public func captureAllAnchorsAndSaveOnBackground() {
        let boxes = [homeBox, searchBox].compactMap { $0 }
        // 1. 同步先把内存中最近一次上报的位置落库（App 退后台几毫秒内即可能被挂起，纯异步 JS 回调经常来不及执行）
        for box in boxes { saveSessionState(for: box) }

        let nowTs = Date().timeIntervalSince1970
        if nowTs - lastBackgroundCaptureAt < 1.5 { return } // .inactive + .background 连续触发时去重
        lastBackgroundCaptureAt = nowTs

        for box in boxes {
            box.webView.evaluateJavaScript(ScriptPack.captureAnchorJS, in: nil, in: .page) { [weak self] evalResult in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .success(let val) = evalResult, let s = val as? String, let data = s.data(using: .utf8),
                       let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let locked = (dict["scrollLocked"] as? Bool) ?? false
                        let reused = (dict["reusedLastGood"] as? Bool) ?? false
                        let st = (dict["scrollTop"] as? NSNumber)?.doubleValue ?? 0
                        let aid = (dict["anchorTweetId"] as? String) ?? ""
                        // 弹窗锁滚动且无历史可信锚点时，拒绝把已有的非零位置覆盖成 0
                        if !(locked && !reused && st == 0 && box.scrollTop > 0) {
                            if !aid.isEmpty { box.anchorTweetId = aid }
                            if let ay = (dict["anchorOffsetY"] as? NSNumber)?.doubleValue { box.anchorOffsetY = ay }
                            if dict["scrollTop"] != nil { box.scrollTop = st }
                        }
                    }
                    self.saveSessionState(for: box)
                }
            }
        }
        Task {
            await SessionManager.shared.refreshFromWebKitCookies()
            CookieVault.shared.saveCookies(await SessionManager.shared.cookies(), force: true)
        }
    }

    private func isPersistableTimelineContext(_ ck: String) -> Bool {
        return ck.hasPrefix("home:") || ck.hasPrefix("explore") || ck.hasPrefix("search:")
    }

    private func isNonTimelinePageUrl(_ urlStr: String) -> Bool {
        return urlStr.contains("/i/flow/") || urlStr.contains("/i/jf/") || urlStr.contains("/onboarding")
            || urlStr.contains("/login") || urlStr.contains("mode=login") || urlStr.contains("mode=signup")
    }

    public func saveSessionState(for box: WebBox, preservePreviousAnchor: Bool = true) {
        guard let tabId = box.kind.sessionTabId else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let uid = SnapshotStore.effectiveOwnerUserId()
        typealias OldRow = (url: String, aid: String, ay: Double, st: Double, ctx: String)
        let oldRows: [OldRow] = (try? sessionDB.query(
            "SELECT last_url, anchor_tweet_id, anchor_offset_y, scroll_top, snapshot_context_key FROM web_session_state WHERE tab_id=?",
            bindings: [tabId]
        ) { s -> OldRow in
            return (SQLiteDatabase.text(s, 0), SQLiteDatabase.optText(s, 1) ?? "", SQLiteDatabase.optDouble(s, 2) ?? 0, SQLiteDatabase.optDouble(s, 3) ?? 0, SQLiteDatabase.optText(s, 4) ?? "")
        }) ?? []
        let old = oldRows.first

        // 防污染：登录页/流程页 URL 与 other/detail/notifications 上下文不覆盖时间线的 last_url 与 snapshot_context_key
        var urlToSave = box.currentURLString.isEmpty ? box.rootURL.absoluteString : box.currentURLString
        if isNonTimelinePageUrl(urlToSave) {
            if let o = old, !o.url.isEmpty, !isNonTimelinePageUrl(o.url) {
                urlToSave = o.url
            } else {
                urlToSave = box.rootURL.absoluteString
            }
        }

        let ctxToSave: String
        if isPersistableTimelineContext(box.contextKey) {
            ctxToSave = box.contextKey
        } else if let o = old, isPersistableTimelineContext(o.ctx) {
            ctxToSave = o.ctx
        } else {
            ctxToSave = box.kind == .home ? "home:foryou" : "explore:default"
        }

        var aidToSave = box.anchorTweetId
        var ayToSave = box.anchorOffsetY
        var stToSave = box.scrollTop
        if preservePreviousAnchor, box.anchorTweetId.isEmpty, let o = old, !o.aid.isEmpty {
            aidToSave = o.aid
            ayToSave = o.ay
            if box.scrollTop == 0 { stToSave = o.st }
        }

        try? sessionDB.run("""
            INSERT OR REPLACE INTO web_session_state
            (tab_id, last_url, last_non_root_back_url, anchor_tweet_id, anchor_offset_y, scroll_top, snapshot_context_key, context_chain_json, owner_user_id, updated_at)
            VALUES (?,?,?,?,?,?,?,?,?,?)
            """, bindings: [
                tabId, urlToSave,
                box.rootURL.absoluteString, aidToSave, ayToSave, stToSave,
                ctxToSave, nil, uid, nowMs
            ])
    }

    public func resetResidentWebViewsAfterLogout() {
        restorePreparedForResident.removeAll()
        for b in [homeBox, searchBox].compactMap({ $0 }) {
            b.isReplayMode = false
            b.mergedReplayFirstBody = nil
            b.replayAnchor = nil
            b.contextKey = b.kind == .home ? "home:foryou" : "explore:default"
            // Explicit user-triggered logout: navigate once to root URL to reflect logged-out state
            b.webView.load(URLRequest(url: b.rootURL))
        }
        stateTick &+= 1
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""

        if scheme == "about" { decisionHandler(.allow); return }
        if scheme == "blob" {
            // Allow internal blob media fetch only for non-top navigation; cancel blob top-level
            decisionHandler(.cancel)
            return
        }
        if ["mailto", "tel", "sms"].contains(scheme) {
            decisionHandler(.cancel)
            UIApplication.shared.open(url, options: [:])
            return
        }
        guard scheme == "http" || scheme == "https" else {
            decisionHandler(.cancel)
            return
        }

        let host = url.host?.lowercased() ?? ""
        let box = box(for: webView)
        let isX = TweetURLNormalizer.isTrustedXHost(host)
        let isTco = host == "t.co"
        if navigationAction.targetFrame?.isMainFrame == true, (!isX || isTco) {
            DiagnosticsKit.shared.log("web", "主文档策略拦截 url=\(url.absoluteString.prefix(180))")
        }

        // Non-X hosts or t.co links (user taps) -> P-08 read-only external page
        if !isX || isTco {
            if navigationAction.targetFrame?.isMainFrame != false {
                decisionHandler(.cancel)
                if navigationAction.navigationType == .linkActivated || isTco {
                    let targetUrl = url.absoluteString
                    if let d = actionDelegate as? WebNavigationHooks {
                        Task { @MainActor in d.onOpenExternalFromWeb(urlString: targetUrl) }
                    }
                }
            } else {
                decisionHandler(.cancel)
            }
            return
        }

        decisionHandler(.allow)
    }

    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target="_blank" links: keep X links inside current WebView (SPA/history back preserved), push external links to P-08
        guard let url = navigationAction.request.url else { return nil }
        let host = url.host?.lowercased() ?? ""
        if TweetURLNormalizer.isTrustedXHost(host) {
            webView.load(navigationAction.request)
        } else if let d = actionDelegate as? WebNavigationHooks {
            Task { @MainActor in d.onOpenExternalFromWeb(urlString: url.absoluteString) }
        }
        return nil
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DiagnosticsKit.shared.log("web", "didFinish url=\(webView.url?.absoluteString.prefix(140) ?? "nil")")
        guard let box = box(for: webView) else { return }
        box.isLoading = false
        if let u = webView.url { box.currentURLString = u.absoluteString }

        if box.isReplayMode {
            box.webView.evaluateJavaScript(ScriptPack.enableSnapshotReplayJS(contextKey: box.replayContextKey), in: nil, in: .page, completionHandler: nil)
        } else if box.kind == .search {
            box.webView.evaluateJavaScript(ScriptPack.disableSnapshotReplayJS(), in: nil, in: .page, completionHandler: nil)
        }
        box.webView.evaluateJavaScript("window.__xdlSetBottomInset && window.__xdlSetBottomInset(14, 0);", in: nil, in: .page, completionHandler: nil)

        if box.isManualRefreshing {
            box.manualRefreshTimeoutWorkItem?.cancel()
            box.isManualRefreshing = false
            // Root refresh returns to top per AC-17
            let path = URL(string: box.currentURLString)?.path ?? ""
            if path == "/home" || path == "/explore" || path.isEmpty {
                box.webView.evaluateJavaScript("window.scrollTo(0, 0);", in: nil, in: .page, completionHandler: nil)
            }
        }

        cookieSyncTask?.cancel()
        cookieSyncTask = Task { [weak self] in
            await SessionManager.shared.refreshFromWebKitCookies()
            _ = self
        }
        boxStateChanged(box)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(webView: webView, error: error)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleLoadFailure(webView: webView, error: error)
    }

    private func handleLoadFailure(webView: WKWebView, error: Error) {
        guard let box = box(for: webView) else { return }
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        let failUrl = ns.userInfo[NSURLErrorFailingURLStringErrorKey] as? String ?? webView.url?.absoluteString ?? ""
        let isMainDoc = failUrl.hasPrefix("https://x.com") || failUrl.hasPrefix("https://twitter.com")
        if isMainDoc || ns.domain != "WebKitErrorDomain" || ns.code != 102 {
            DiagnosticsKit.shared.log("web", "导航失败 main=\(isMainDoc) domain=\(ns.domain) code=\(ns.code) desc=\(ns.localizedDescription) url=\(failUrl.prefix(150))")
        }
        if box.isManualRefreshing {
            box.manualRefreshTimeoutWorkItem?.cancel()
            box.isManualRefreshing = false
            stateTick &+= 1
            (actionDelegate as? WebNavigationHooks)?.onManualRefreshFailed()
        }
        box.isLoading = false
        stateTick &+= 1
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Allowed ONLY on renderer process termination (white-screen defense per NFR/§6.8)
        guard let box = box(for: webView) else { return }
        DiagnosticsKit.shared.log("web", "WebContent 进程终止，执行恢复加载 \(box.currentURLString)")
        box.isReplayMode = false
        webView.reload()
        stateTick &+= 1
    }
}

@MainActor
public protocol WebNavigationHooks: AnyObject {
    func onOpenExternalFromWeb(urlString: String)
    func onManualRefreshFailed()
}
