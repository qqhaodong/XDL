import Foundation
import SwiftUI
import UIKit
import WebKit

public final class ConfirmRequest: ObservableObject, Identifiable {
    public let id = UUID().uuidString
    public let title: String
    public let message: String
    public let confirmTitle: String
    public let isDestructive: Bool
    public let showsDeleteOriginalToggle: Bool
    @Published public var deleteOriginalChecked: Bool
    public let onConfirm: (Bool) -> Void

    public init(
        title: String,
        message: String,
        confirmTitle: String,
        isDestructive: Bool = false,
        showsDeleteOriginalToggle: Bool = false,
        deleteOriginalChecked: Bool = true,
        onConfirm: @escaping (Bool) -> Void
    ) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.isDestructive = isDestructive
        self.showsDeleteOriginalToggle = showsDeleteOriginalToggle
        self.deleteOriginalChecked = deleteOriginalChecked
        self.onConfirm = onConfirm
    }
}

public enum PushPage: Identifiable, Equatable {
    case notifications
    case external(urlString: String)
    case settingsSub(String) // "quality", "concurrency", "licenses", "licenseText", "legal", "renew", "developer", "storageDetail"

    public var id: String {
        switch self {
        case .notifications: return "push:notifications"
        case .external(let u): return "push:external:" + u
        case .settingsSub(let s): return "push:settings:" + s
        }
    }
}

public struct LoginPresentation: Identifiable {
    public let id = UUID().uuidString
    public let target: LoginTarget
    public let box: WebBox
}

@MainActor
public final class RouterCoordinator: ObservableObject, BridgeActionDelegate, WebNavigationHooks {
    public static let shared = RouterCoordinator()

    @Published public var selectedTab: TabId = .home
    @Published public var pushStack: [PushPage] = []
    @Published public var mediaPickerDraft: MediaPickerDraft?
    @Published public var activeConfirm: ConfirmRequest?
    @Published public var activePlayerSession: PlayerSession?
    @Published public var activeImageViewer: ImageViewerLaunch?
    @Published public var loginPresentation: LoginPresentation?

    @Published public var toastText: String?
    @Published public var toastActionTitle: String?
    @Published public var toastAction: (() -> Void)?
    @Published public var showHomeSigningTip: Bool = false
    @Published public var resumeBannerByKind: [String: String] = [:]

    // Track boxes for pushed pages / login pages (key = PushPage.id or LoginPresentation.id)
    public private(set) var auxiliaryBoxes: [String: WebBox] = [:]
    private var loginPollTimer: Timer?
    private var toastWorkItem: DispatchWorkItem?
    private var initialized = false
    private var activeParsingDrafts: [String: Int] = [:]

    private init() {}

    public func start() {
        guard !initialized else { return }
        initialized = true

        WebContainerManager.shared.actionDelegate = self
        DownloadScheduler.shared.onToast = { [weak self] msg in self?.showToast(msg) }
        DownloadScheduler.shared.onTasksChanged = { [weak self] tweetIds in
            self?.syncTweetQueueBadges(tweetIds)
        }
        DownloadScheduler.shared.startIfNeeded()

        SessionManager.shared.onSessionCleared = { [weak self] in
            self?.auxiliaryBoxes.removeAll()
            self?.pushStack.removeAll()
            self?.loginPresentation = nil
            WebContainerManager.shared.resetResidentWebViewsAfterLogout()
            self?.auxiliaryBoxes.removeAll()
        }

        Task { await maybeShowSigningReminderOnLaunch() }
    }

    // MARK: - Toast

    public func showToast(_ text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        toastWorkItem?.cancel()
        toastText = text
        toastActionTitle = actionTitle
        toastAction = action
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.toastText = nil
                self?.toastActionTitle = nil
                self?.toastAction = nil
            }
        }
        toastWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (action != nil ? 4.5 : 2.6), execute: work)
    }

    public func dismissToast() {
        toastWorkItem?.cancel()
        toastText = nil
        toastActionTitle = nil
        toastAction = nil
    }

    private func showSigningTipIfNeeded() {
        Task { await maybeShowSigningReminderOnLaunch() }
    }

    private func maybeShowSigningReminderOnLaunch() async {
        guard let exp = SigningInspector.expirationDate(), SigningInspector.shouldWarn(expiration: exp) else {
            showHomeSigningTip = false
            return
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        let key = "last_cert_warn_shown_date"
        let last = UserDefaults.standard.string(forKey: key) ?? ""
        if last != today {
            UserDefaults.standard.set(today, forKey: key)
            showHomeSigningTip = true
            LocalNotifier.shared.scheduleSigningReminders(expiration: exp)
        }
    }

    public var signingWarningMessage: String? {
        guard let exp = SigningInspector.expirationDate(), SigningInspector.shouldWarn(expiration: exp) else { return nil }
        let f = DateFormatter()
        f.dateFormat = "M 月 d 日"
        return "侧载签名将于 \(f.string(from: exp)) 到期，请及时用原 Bundle ID 覆盖续签（不要卸载）"
    }

    // MARK: - Tab switching (keep-alive, login gate)

    public func selectTab(_ tab: TabId) {
        switch tab {
        case .home, .search:
            // PRD §3.1 / AC-19: tapping home/search when not logged in guides to login (success lands on target)
            if !SessionManager.shared.isLoggedIn {
                selectedTab = tab
                let target: LoginTarget = (tab == .home) ? .homeTimeline : .explore
                requestLogin(target: target)
                return
            }
        default:
            break
        }
        selectedTab = tab
    }

    public func openNotificationsEntry() {
        if SessionManager.shared.isLoggedIn {
            pushNotificationsPage()
        } else {
            requestLogin(target: .notifications)
        }
    }

    // MARK: - Push pages (P-07 / P-08 / settings subpages)

    public func pushNotificationsPage() {
        let page = PushPage.notifications
        if !pushStack.contains(page) {
            if auxiliaryBoxes[page.id] == nil, let url = URL(string: AppConstants.notificationsUrl) {
                auxiliaryBoxes[page.id] = WebContainerManager.shared.makeTemporaryBox(kind: .notifications, url: url)
                auxiliaryBoxes[page.id]?.webView.load(URLRequest(url: url))
            }
            pushStack.append(page)
        }
    }

    public func pushExternalPage(urlString: String) {
        guard let url = URL(string: urlString), url.scheme == "https" || url.scheme == "http" else {
            showToast("链接地址无效")
            return
        }
        let page = PushPage.external(urlString: urlString)
        if auxiliaryBoxes[page.id] == nil {
            let box = WebContainerManager.shared.makeTemporaryBox(kind: .external, url: url)
            auxiliaryBoxes[page.id] = box
            box.webView.load(URLRequest(url: url, timeoutInterval: 30))
        }
        pushStack.append(page)
    }

    public func pushSettingsSub(_ key: String) {
        pushStack.append(.settingsSub(key))
    }

    public func popTopPushPage() {
        guard let top = pushStack.popLast() else { return }
        // Notifications SPA sub-route goes back inside notifications WebView first (PRD §10.1 item 1)
        if case .notifications = top, let box = auxiliaryBoxes[top.id], box.webView.canGoBack {
            // If still on notifications root vs sub-route, back button pops native page; user can use inner back for sub-route.
            // Per §3.3: 通知详情子路由优先在通知容器内退一层 — handled in handleBack()
        }
        destroyAuxBox(for: top.id)
    }

    private func destroyAuxBox(for key: String) {
        if let box = auxiliaryBoxes.removeValue(forKey: key) {
            WebContainerManager.shared.destroyTemporaryBox(id: box.id)
        }
    }

    // MARK: - Login P-05 flow

    public func requestLogin(target: LoginTarget) {
        dismissActiveLoginContainer()
        guard let url = URL(string: target.urlString) else { return }
        let box = WebContainerManager.shared.makeTemporaryBox(kind: .login, url: url)
        box.webView.load(URLRequest(url: url, timeoutInterval: 30))
        let lp = LoginPresentation(target: target, box: box)
        loginPresentation = lp

        // Poll cookie state periodically (OAuth/2FA SPA redirects don't always fire route bridge because login scripts excluded)
        loginPollTimer?.invalidate()
        loginPollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkLoginCompletion()
            }
        }
        showToast("请在官方网页完成登录，原生不会读取密码")
    }

    private func dismissActiveLoginContainer() {
        loginPollTimer?.invalidate()
        loginPollTimer = nil
        if let lp = loginPresentation {
            WebContainerManager.shared.destroyTemporaryBox(id: lp.box.id)
            loginPresentation = nil
        }
    }

    public func cancelLogin() {
        dismissActiveLoginContainer()
        showToast("已取消登录")
    }

    public func checkLoginCompletion() async {
        guard let lp = loginPresentation else { return }
        let cookies = await SessionManager.shared.cookies()
        SessionManager.shared.updateAuthState(from: cookies)
        guard SessionManager.shared.isLoggedIn else { return }

        // Ensure URL is not still inside the auth flow itself
        let currentUrl = lp.box.webView.url?.absoluteString ?? ""
        let comps = URL(string: currentUrl)
        let path = comps?.path ?? ""
        let query = comps?.query ?? ""
        if path.contains("/i/flow/login") || path.contains("/i/flow/signup") || path.contains("/i/jf") || (path.contains("/onboarding") && (query.contains("mode=login") || query.contains("mode=signup"))) { return }

        // Login succeeded -> close P-05 and land on exact target
        CookieVault.shared.saveCookies(cookies, force: true)
        let target = lp.target
        dismissActiveLoginContainer()
        showToast("登录成功")

        switch target {
        case .homeTimeline:
            selectedTab = .home
            navigateResidentToRoot(kind: .home, urlString: AppConstants.homeRoot)
        case .explore:
            selectedTab = .search
            navigateResidentToRoot(kind: .search, urlString: AppConstants.exploreRoot)
        case .notifications:
            selectedTab = .settings
            pushNotificationsPage()
        case .restoreURL(let urlStr):
            // Mid-session re-login -> return to original business URL
            let kind: WebContainerKind = (URL(string: urlStr)?.path.hasPrefix("/explore") == true) ? .search : .home
            selectedTab = (kind == .search) ? .search : .home
            let box = WebContainerManager.shared.ensureResidentBox(for: kind)
            Task {
                await WebContainerManager.shared.initialLoadIfNeeded(box: box)
                if let u = URL(string: urlStr) { box.webView.load(URLRequest(url: u)) }
            }
        }
    }

    private func navigateResidentToRoot(kind: WebContainerKind, urlString: String) {
        let box = WebContainerManager.shared.ensureResidentBox(for: kind)
        Task { [weak self] in
            guard let self else { return }
            await WebContainerManager.shared.initialLoadIfNeeded(box: box)
            // Navigate to root ONLY if current URL is login flow or user explicitly logged in from login target
            let currentPath = URL(string: box.currentURLString)?.path ?? ""
            if box.webView.url == nil || currentPath.contains("login") || currentPath.contains("/i/flow") {
                if let u = URL(string: urlString) { box.webView.load(URLRequest(url: u)) }
            }
            self.stateTickRefresh()
        }
    }

    private func stateTickRefresh() {
        WebContainerManager.shared.stateTick &+= 1
    }

    // MARK: - Unified Back State Machine (PRD §2.3 + O6 + §3.3)

    public func handleBack() -> Bool {
        // C1: confirm dialog (topmost modal) -> pop without side effects
        if activeConfirm != nil {
            activeConfirm = nil
            return true
        }
        // C2: M-01 picker -> cancel discards draft (0 tasks created)
        if mediaPickerDraft != nil {
            mediaPickerDraft = nil
            return true
        }
        // C3: full-screen layers: viewer then player (though player renders on top of all)
        if activePlayerSession != nil {
            activePlayerSession?.closeOnce()
            return true
        }
        if activeImageViewer != nil {
            activeImageViewer = nil
            return true
        }
        // C4: login P-05
        if loginPresentation != nil {
            // Show confirm on cancel? Keep direct cancel to return to trigger page cleanly (with explicit M confirm via button optional)
            activeConfirm = ConfirmRequest(
                title: "取消登录？",
                message: "取消后需要登录的功能将暂时不可用，可稍后从设置或页面重新登录。",
                confirmTitle: "确认取消登录",
                onConfirm: { [weak self] _ in self?.cancelLogin() }
            )
            return true
        }
        // C5: native push stack (P-07 / P-08 / settings sub-pages) — P-07 sub-route goes back inside first
        if let top = pushStack.last {
            if case .notifications = top, let box = auxiliaryBoxes[top.id], box.webView.canGoBack {
                let p = URL(string: box.currentURLString)?.path ?? ""
                if p != "/notifications" {
                    box.webView.goBack()
                    return true
                }
            }
            popTopPushPage()
            return true
        }
        // C6: current tab business WebView non-root & canGoBack -> goBack() (never reload)
        if selectedTab == .home || selectedTab == .search {
            let kind: WebContainerKind = selectedTab == .home ? .home : .search
            let box = WebContainerManager.shared.ensureResidentBox(for: kind)
            let path = URL(string: box.currentURLString)?.path ?? ""
            let rootPath = kind == .home ? "/home" : "/explore"
            if box.webView.canGoBack && path != rootPath {
                box.webView.goBack()
                return true
            }
        }
        // C7: switch back to home tab if not on home
        if selectedTab != .home {
            selectedTab = .home
            return true
        }
        // Already at home root
        return false
    }

    // MARK: - Manual refresh

    public func manualRefreshCurrent(source: WebContainerKind? = nil, boxOverride: WebBox? = nil) {
        let box: WebBox
        if let b = boxOverride {
            box = b
        } else if let src = source, src == .notifications || src == .external || src == .login {
            if let top = pushStack.last, src == .notifications, let b = auxiliaryBoxes[top.id] {
                b.webView.reload()
                return
            } else {
                showToast("请稍候或稍后再试")
                return
            }
        } else {
            let kind: WebContainerKind = selectedTab == .search ? .search : .home
            box = WebContainerManager.shared.ensureResidentBox(for: kind)
        }
        guard !box.isManualRefreshing else { return }
        WebContainerManager.shared.manualRefresh(box: box, onToast: { [weak self] m in self?.showToast(m) })
        showToast(box.kind == .search ? "正在返回探索页…" : "正在刷新…")
    }

    // MARK: - Media selection M-01 & single-media flow

    /// Check current history at submission, since a task can finish while the picker or player is open.
    func requestDownload(
        _ items: [UnifiedMediaItem],
        from presenter: UIViewController? = nil,
        onEnqueued: @escaping (BatchEnqueueResult) -> Void
    ) {
        let db = DownloadDB.shared
        var excluded = db.activeDedupeKeys()
        let candidates = items.filter { $0.isSelectable && excluded.insert($0.dedupeKey).inserted }
        guard !candidates.isEmpty else {
            onEnqueued(BatchEnqueueResult(addedTasks: [], skippedCount: items.count, autoDownloadApplied: SettingsStore.shared.settings.autoDownload))
            return
        }
        let completed = db.downloadedDedupeKeys()
        let repeatCount = candidates.filter { completed.contains($0.dedupeKey) }.count
        let enqueue = {
            onEnqueued(DownloadScheduler.shared.enqueueItems(candidates, sourceToast: false))
        }
        guard repeatCount > 0 else {
            enqueue()
            return
        }

        let title = "再次下载？"
        let message = candidates.count == 1
            ? "该\(candidates[0].kind.badgeTitle)已下载过，再次下载会在相册中保存一份副本。"
            : "所选的 \(candidates.count) 项媒体中有 \(repeatCount) 项已下载过。继续下载会为这些项目另存副本。"
        let confirmTitle = candidates.count == 1 ? "再次下载" : "继续下载"
        if let presenter {
            // The full-screen player and image viewer both sit above the root confirmation overlay.
            guard presenter.presentedViewController == nil else { return }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: confirmTitle, style: .default) { _ in enqueue() })
            presenter.present(alert, animated: true)
        } else {
            guard activeConfirm == nil else { return }
            activeConfirm = ConfirmRequest(title: title, message: message, confirmTitle: confirmTitle) { _ in enqueue() }
        }
    }

    public func confirmMediaPicker(_ checkedIds: Set<String>) {
        guard let draft = mediaPickerDraft else { return }
        let selected = draft.items.filter { checkedIds.contains($0.id) && $0.isSelectable }
        if selected.isEmpty { return }
        requestDownload(selected) { [weak self] result in
            guard let self else { return }
            if self.mediaPickerDraft?.id == draft.id { self.mediaPickerDraft = nil }
            if result.addedTasks.isEmpty {
                self.showToast("所选媒体已在下载队列中", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
            } else if result.autoDownloadApplied {
                self.showToast("已添加 \(result.addedTasks.count) 个下载任务", actionTitle: "查看") { [weak self] in self?.jumpToDownloads() }
            } else {
                self.showToast("已加入队列（暂停中），可在下载页手动开始", actionTitle: "去下载") { [weak self] in self?.jumpToDownloads() }
            }
        }
    }

    public func jumpToDownloads() {
        selectedTab = .downloads
        SettingsStore.shared.setDownloadSegment("active")
    }

    public func retryFailedPickerItem(itemId: String) {
        guard let draft = mediaPickerDraft,
              let target = draft.items.first(where: { $0.id == itemId }) else { return }
        let targetVI = target.videoIndex ?? 1

        // Mark placeholder loading in place
        if var cur = mediaPickerDraft, let pos = cur.items.firstIndex(where: { $0.id == itemId }) {
            cur.items[pos].buildState = .failed("重试解析中…")
            mediaPickerDraft = cur
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let bundle = try await ParseEngine.shared.parse(tweetUrl: target.tweetUrl, refresh: true)
                guard var cur = self.mediaPickerDraft, cur.id == draft.id,
                      let pos = cur.items.firstIndex(where: { $0.id == itemId }) else { return }

                let group = bundle.group(forMediaIndex: targetVI) ?? bundle.groups.first
                let chosen = group?.variant(forQuality: SettingsStore.shared.settings.defaultQuality) ?? group?.best
                guard let group, let chosen else {
                    cur.items[pos].buildState = .failed("重试后该视频分组仍无可用片源")
                    self.mediaPickerDraft = cur
                    self.showToast("重试后仍未找到该视频片源")
                    return
                }

                let activeKeys = DownloadDB.shared.activeDedupeKeys()
                let doneKeys = DownloadDB.shared.downloadedDedupeKeys()
                let poster = (group.thumbnail?.isEmpty == false) ? group.thumbnail : target.posterFallback()
                let kind: MediaKind = target.kind == .gif ? .gif : .video

                var replacement = UnifiedMediaItem(
                    id: target.id, // Reuse slot ID for 1:1 replacement
                    tweetId: cur.tweetId,
                    tweetUrl: cur.tweetUrl,
                    kind: kind,
                    videoIndex: targetVI,
                    imageIndex: nil,
                    imageMediaKey: nil,
                    mediaOrder: target.mediaOrder,
                    quality: chosen.quality,
                    qualityLabel: chosen.qualityDisplay,
                    format: "mp4",
                    width: chosen.width ?? target.width,
                    height: chosen.height ?? target.height,
                    remoteUrl: chosen.url,
                    thumbRemoteUrl: poster,
                    previewUrl: poster,
                    urlLarge: nil,
                    sourceKind: target.sourceKind,
                    originTab: cur.originTab,
                    durationSec: nil,
                    buildState: .ready,
                    inActiveQueue: activeKeys.contains(UnifiedMediaItem.makeDedupeKey(tweetId: cur.tweetId, kind: kind, videoIndex: targetVI, imageMediaKey: nil, quality: chosen.quality)),
                    downloadedBefore: doneKeys.contains(UnifiedMediaItem.makeDedupeKey(tweetId: cur.tweetId, kind: kind, videoIndex: targetVI, imageMediaKey: nil, quality: chosen.quality)),
                    defaultChecked: true
                )
                replacement.defaultChecked = !replacement.inActiveQueue
                cur.items[pos] = replacement
                if replacement.isSelectable {
                    cur.checkedIds.insert(target.id) // Newly resolved items default checked
                } else {
                    cur.checkedIds.remove(target.id)
                }
                self.mediaPickerDraft = cur
                self.showToast("视频解析成功，已自动勾选")
            } catch {
                guard var cur = self.mediaPickerDraft, cur.id == draft.id,
                      let pos = cur.items.firstIndex(where: { $0.id == itemId }) else { return }
                let msg = (error as? ParseError)?.message ?? error.localizedDescription
                cur.items[pos].buildState = .failed(msg)
                self.mediaPickerDraft = cur
                self.showToast("重试仍失败：\(msg)")
            }
        }
    }

    // MARK: - Player & Viewer opening helpers (≤100ms modal open)

    public func openPlayer(items: [PlayerItem], initialVideoIndex: Int) {
        DiagnosticsKit.shared.log("player", "openPlayer 原生播放器引擎=\(AppConstants.iosEngineName) items=\(items.count) initIdx=\(initialVideoIndex)")
        let session = PlayerSession(items: items, initialVideoIndex: initialVideoIndex)
        activePlayerSession = session
        PlayerPresenter.shared.present(session: session)
        // Enrich multi-video sequence in background via single-flight ParseEngine cache (does not interrupt playback)
        if let first = items.first, !first.tweetUrl.isEmpty, !items.allSatisfy({ $0.localTask != nil || $0.localFileURL != nil }) {
            Task { [weak session] in
                guard let bundle = try? await ParseEngine.shared.parse(tweetUrl: first.tweetUrl, refresh: false) else { return }
                await MainActor.run {
                    guard let session, !session.isClosing else { return }
                    self.enrichPlayerSessionItems(session, bundle: bundle, originTab: first.originTab)
                }
            }
        }
    }

    private func enrichPlayerSessionItems(_ session: PlayerSession, bundle: ParseBundle, originTab: String) {
        guard bundle.groups.count > 1 else { return }
        let currentVI = session.currentItem?.videoIndex ?? session.index + 1
        let defaultQ = SettingsStore.shared.settings.defaultQuality
        let allTasks = DownloadDB.shared.fetchAll()

        let newItems: [PlayerItem] = bundle.groups.compactMap { g in
            guard let chosen = g.variant(forQuality: defaultQ) ?? g.best else { return nil }
            let existing = session.items.first { $0.videoIndex == g.mediaIndex }
            let localTask = allTasks.first { $0.status == .completed && $0.tweetId == bundle.tweetId && $0.videoIndex == g.mediaIndex && $0.kind.isVideoLike }
            return PlayerItem(
                id: existing?.id ?? UUID().uuidString,
                title: existing?.title ?? "视频 \(g.mediaIndex)",
                videoIndex: g.mediaIndex,
                width: chosen.width ?? existing?.width ?? 0,
                height: chosen.height ?? existing?.height ?? 0,
                posterUrl: existing?.posterUrl ?? g.thumbnail ?? nil,
                localTask: localTask,
                directCdnUrl: existing?.directCdnUrl ?? chosen.url,
                quality: chosen.quality,
                tweetId: bundle.tweetId,
                tweetUrl: bundle.tweetUrl,
                originTab: originTab
            )
        }
        guard newItems.count > 1 else { return }
        session.items = newItems
        if let newIdx = newItems.firstIndex(where: { $0.videoIndex == currentVI }) {
            // Update index pointer ONLY if user hasn't manually switched mid-load
            if session.index < newItems.count && newItems[session.index].videoIndex != currentVI {
                session.index = newIdx
            }
        }
        session.notifyState()
    }

    public func openImageViewer(items: [ImageSequenceItem], initialIndex: Int, tweetId: String, tweetUrl: String) {
        guard !items.isEmpty else { return }
        activeImageViewer = ImageViewerLaunch(items: items, initialIndex: initialIndex, tweetId: tweetId, tweetUrl: tweetUrl)
    }

    // MARK: - Sync badges to JS without DOM rebuild

    public func syncTweetQueueBadges(_ tweetIds: [String]) {
        let nonCompleted = DownloadDB.shared.nonCompletedTweetIds()
        for tid in tweetIds.prefix(64) {
            let has = nonCompleted.contains(tid)
            let js = "window.__xdlSetTweetQueueBadge && window.__xdlSetTweetQueueBadge('\(tid)', \(has ? "true" : "false"));"
            for wv in WebContainerManager.shared.activeBusinessWebViewsSnapshot() {
                wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
            }
        }
    }

    // MARK: - BridgeActionDelegate

    public func handleDownloadTapped(params: [String: Any]) {
        let tweetId = (params["tweetId"] as? String) ?? ""
        let tweetUrl = (params["tweetUrl"] as? String) ?? ""
        let videoDomCount = (params["videoDomCount"] as? NSNumber)?.intValue ?? 0
        let rawItems = (params["items"] as? [[String: Any]]) ?? []
        let domItems = rawItems.map { DomMediaItem.from(dict: $0) }
        let ctx = params["context"] as? [String: Any]
        let originTab = (ctx?["originTab"] as? String) ?? "home"

        DiagnosticsKit.shared.log("download", "下载按钮点击 tweetId=\(tweetId) domItems=\(domItems.count) videoDom=\(videoDomCount) autoDownload=\(SettingsStore.shared.settings.autoDownload)")

        // Explicit re-tap on a tweet that already has paused tasks = manual start/resume command (AC-24).
        // Resume those paused tasks FIRST regardless of autoDownload OFF (never touches non-paused tasks -> D6 safe).
        let pausedIds = DownloadDB.shared.fetchAll()
            .filter { $0.tweetId == tweetId && $0.status == .paused }
            .map { $0.id }
        var resumedCount = 0
        if !pausedIds.isEmpty {
            DownloadScheduler.shared.startIfNeeded()
            DownloadScheduler.shared.resumeManual(ids: pausedIds)
            resumedCount = pausedIds.count
            DiagnosticsKit.shared.log("download", "手动恢复暂停任务 count=\(resumedCount) tweetId=\(tweetId)")
        }

        if domItems.isEmpty && videoDomCount == 0 {
            if resumedCount > 0 {
                showToast("已重新开始下载 \(resumedCount) 个暂停任务", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
            } else {
                showToast("该推文没有可下载的图片或视频")
            }
            return
        }

        if resumedCount > 0 && tweetUrl.isEmpty {
            showToast("已重新开始下载 \(resumedCount) 个暂停任务", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
            return
        }

        setTweetParsingBadge(tweetId, parsing: true)
        if videoDomCount > 0 {
            showToast("正在解析视频直链…")
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setTweetParsingBadge(tweetId, parsing: false) }

            var bundle: ParseBundle? = nil
            var failureMsg: String? = nil
            let hasVideo = videoDomCount > 0 || domItems.contains { $0.type == "video" }

            if hasVideo {
                do {
                    bundle = try await ParseEngine.shared.parse(tweetUrl: tweetUrl, refresh: false)
                } catch let pe as ParseError {
                    failureMsg = pe.message
                    DiagnosticsKit.shared.log("parse", "内置解析失败 code=\(pe.code): \(pe.message)")
                } catch {
                    failureMsg = error.localizedDescription
                }
            }

            let activeKeys = DownloadDB.shared.activeDedupeKeys()
            let doneKeys = DownloadDB.shared.downloadedDedupeKeys()
            let outcome = MediaAssembler.build(
                tweetId: tweetId,
                tweetUrl: tweetUrl,
                domItems: domItems,
                videoDomCount: videoDomCount,
                originTab: originTab,
                defaultQuality: SettingsStore.shared.settings.defaultQuality,
                activeDedupeKeys: activeKeys,
                downloadedDedupeKeys: doneKeys,
                parseBundle: bundle,
                parseFailureMessage: failureMsg
            )

            let items = outcome.items
            let selectableItems = items.filter { $0.isSelectable }
            let failedRetryable = items.filter { !$0.buildState.isReady }

            // PRD §6.5: total downloadable == 0 and no retryable failed video -> Toast empty (or report manual resume if done)
            if selectableItems.isEmpty && failedRetryable.isEmpty {
                if resumedCount > 0 {
                    showToast("已重新开始下载 \(resumedCount) 个暂停任务", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
                } else {
                    showToast("该推文的媒体已在下载队列中", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
                }
                return
            }

            // Single media skips the picker, but still checks for a previous download.
            if items.count == 1, let only = items.first, only.isSelectable {
                self.requestDownload([only]) { [weak self] r in
                    guard let self else { return }
                    if r.addedTasks.isEmpty {
                        if resumedCount > 0 {
                            self.showToast("已重新开始下载 \(resumedCount) 个暂停任务", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
                        } else {
                            self.showToast("该媒体已在下载队列中", actionTitle: "去查看") { [weak self] in self?.jumpToDownloads() }
                        }
                    } else if r.autoDownloadApplied {
                        self.showToast("已开始下载该媒体", actionTitle: "查看") { [weak self] in self?.jumpToDownloads() }
                    } else {
                        self.showToast("已加入队列（暂停中），可在下载页手动开始", actionTitle: "去下载") { [weak self] in self?.jumpToDownloads() }
                    }
                }
                return
            }

            // Multi-media OR partial failure with placeholders -> present M-01 draft (default all selectable checked)
            DiagnosticsKit.shared.log("download", "弹出媒体选择框 tweetId=\(tweetId) items=\(items.count) selectable=\(selectableItems.count) resumed=\(resumedCount)")
            let draft = MediaPickerDraft(
                tweetId: tweetId,
                tweetUrl: tweetUrl,
                items: items,
                domItemsSnapshot: domItems,
                videoDomCount: videoDomCount,
                originTab: originTab
            )
            self.mediaPickerDraft = draft
        }
    }

    private func setTweetParsingBadge(_ tweetId: String, parsing: Bool) {
        let idEsc = tweetId.filter { $0.isNumber }
        let js = """
        (function(){
          var bs = document.querySelectorAll('[data-xdl-injected="1"]');
          for (var i=0;i<bs.length;i++) {
            if (\(!parsing)) {
              if (bs[i].dataset.xdlParsing === '1') { bs[i].dataset.xdlParseStart = '0'; bs[i].style.opacity = '1'; }
              bs[i].dataset.xdlParsing = '0';
              continue;
            }
            if (bs[i].dataset.xdlTweetId === '\(idEsc)') {
              bs[i].dataset.xdlParseStart = String(Date.now());
              bs[i].dataset.xdlParsing = \(parsing ? "'1'" : "'0'");
              bs[i].style.opacity = \(parsing ? "'0.55'" : "'1'");
            }
          }
        })();
        """
        for wv in WebContainerManager.shared.activeBusinessWebViewsSnapshot() {
            wv.evaluateJavaScript(js, in: nil, in: .page, completionHandler: nil)
        }
    }

    public func handleVideoTapped(params: [String: Any]) {
        let tweetId = (params["tweetId"] as? String) ?? ""
        let tweetUrl = (params["tweetUrl"] as? String) ?? ""
        let videoIndex = (params["videoIndex"] as? NSNumber)?.intValue ?? 1
        let posterUrl = params["posterUrl"] as? String
        let domWidth = (params["domWidth"] as? NSNumber)?.intValue ?? 0
        let domHeight = (params["domHeight"] as? NSNumber)?.intValue ?? 0
        let ctx = params["context"] as? [String: Any]
        let originTab = (ctx?["originTab"] as? String) ?? "home"

        // Local-first completed task match for exact videoIndex
        let allTasks = DownloadDB.shared.fetchAll()
        let localTask = allTasks.first {
            $0.status == .completed && $0.tweetId == tweetId && $0.kind.isVideoLike &&
            ($0.videoIndex == videoIndex || ($0.videoIndex == nil && videoIndex == 1))
        }

        let quality = SettingsStore.shared.settings.defaultQuality
        let item = PlayerItem(
            title: "推文视频",
            videoIndex: videoIndex,
            width: domWidth,
            height: domHeight,
            posterUrl: posterUrl,
            localTask: localTask,
            quality: quality,
            tweetId: tweetId,
            tweetUrl: tweetUrl,
            originTab: originTab
        )
        // Open native full-screen player container IMMEDIATELY (<100ms) — parse runs asynchronously inside
        openPlayer(items: [item], initialVideoIndex: videoIndex)
    }

    public func handleImageTapped(params: [String: Any]) {
        let tweetId = (params["tweetId"] as? String) ?? ""
        let tweetUrl = (params["tweetUrl"] as? String) ?? ""
        let tappedIndex = (params["tappedIndex"] as? NSNumber)?.intValue ?? 0
        let rawImgs = (params["images"] as? [[String: Any]]) ?? []

        var list: [ImageSequenceItem] = []
        for (idx, d) in rawImgs.enumerated() {
            let orig = (d["urlOrig"] as? String) ?? ""
            guard !orig.isEmpty else { continue }
            let large = (d["urlLarge"] as? String) ?? orig
            let preview = (d["previewUrl"] as? String) ?? large
            let mediaKey = RangeSupport.pbsUrls(orig).id
            list.append(ImageSequenceItem(
                urlOrig: orig, urlLarge: large, previewUrl: preview,
                imageMediaKey: mediaKey,
                imageIndex: (d["imageIndex"] as? NSNumber)?.intValue ?? (idx + 1),
                mediaOrder: (d["mediaOrder"] as? NSNumber)?.intValue ?? (idx + 1)
            ))
        }
        guard !list.isEmpty else { return }
        openImageViewer(items: list, initialIndex: tappedIndex, tweetId: tweetId, tweetUrl: tweetUrl)
    }

    public func handleRouteChanged(params: [String: Any], source: WebContainerKind) {
        guard let box = WebContainerManager.shared.boxByKindOrUrl(source, params: params) else { return }
        if let url = params["url"] as? String { box.currentURLString = url }
        if let ck = params["contextKey"] as? String, !ck.isEmpty {
            // Preserve contextKey for search keyword isolation AND keep JS snapshot contextKey in sync
            box.contextKey = ck
            let esc = ck.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            box.webView.evaluateJavaScript("window.__XDL__ && window.__XDL__.updateSnapshotContextKey && window.__XDL__.updateSnapshotContextKey('\(esc)');", in: nil, in: .page, completionHandler: nil)
        }
        if let ot = params["originTab"] as? String { box.originTab = ot }
        if let title = params["title"] as? String { box.pageTitle = title }
        SessionManager.shared.noteAccountHandle(fromUrl: box.currentURLString)
        Task { await SessionManager.shared.refreshFromWebKitCookies() }

        // Snapshot replay on home when user navigates to following/foryou sub-tab context
        WebContainerManager.shared.saveSessionState(for: box)
        WebContainerManager.shared.boxStateChanged(box)
    }

    public func handleOpenExternal(urlString: String) {
        pushExternalPage(urlString: urlString)
    }

    public func onOpenExternalFromWeb(urlString: String) {
        pushExternalPage(urlString: urlString)
    }

    public func handleExternalProtocol(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url, options: [:])
    }

    public func handleSessionSuspect(reason: String, source: WebContainerKind) {
        DiagnosticsKit.shared.log("session", "会话疑似失效 (\(source.rawValue)): \(reason)")
        Task { [weak self] in
            await SessionManager.shared.refreshFromWebKitCookies()
            if !SessionManager.shared.isLoggedIn {
                await MainActor.run {
                    self?.showToast("登录状态已失效，请重新登录")
                }
            }
        }
    }

    public func handleAnchorReport(params: [String: Any], source: WebContainerKind) {
        let box = source == .home ? WebContainerManager.shared.homeBox : WebContainerManager.shared.searchBox
        guard let b = box else { return }
        if b.kind == .search && b.isManualRefreshing { return }
        let ck = (params["contextKey"] as? String) ?? ""
        let isTimelineCk = ck.hasPrefix("home:") || ck.hasPrefix("explore") || ck.hasPrefix("search:")
        // 详情页 / 弹窗路由 / 登录页（contextKey 为 detail:、other、notifications 等）上报的位置绝不污染时间线锚点
        guard isTimelineCk else { return }
        let boxCk = b.contextKey
        if boxCk.hasPrefix("home:") || boxCk.hasPrefix("search:") || boxCk.hasPrefix("explore") {
            // 子流/搜索词不一致时不串写（例如从 forYou 切到 following 瞬间迟到的 forYou 锚点）
            if ck != boxCk && !(boxCk == "explore:default" && ck.hasPrefix("explore")) { return }
        }

        let locked = (params["scrollLocked"] as? Bool) ?? false
        let reused = (params["reusedLastGood"] as? Bool) ?? false
        let st = (params["scrollTop"] as? NSNumber)?.doubleValue ?? b.scrollTop
        let aid = (params["anchorTweetId"] as? String) ?? ""
        if locked && !reused && st == 0 && b.scrollTop > 0 { return }

        if !aid.isEmpty { b.anchorTweetId = aid }
        if let ay = (params["anchorOffsetY"] as? NSNumber)?.doubleValue { b.anchorOffsetY = ay }
        if params["scrollTop"] != nil { b.scrollTop = st }
        WebContainerManager.shared.saveSessionState(for: b)
    }

    public func handleFirstScreenReady(params: [String: Any], source: WebContainerKind) {
        let box: WebBox? = (source == .home) ? WebContainerManager.shared.homeBox : WebContainerManager.shared.searchBox
        guard let b = box, b.isReplayMode, !b.replayAnchorRestored else { return }
        WebContainerManager.shared.restoreAnchorInBox(b)
        showToast("已恢复上次浏览内容")
        b.isReplayMode = false // Stop intercepting subsequent pagination requests; snapshot recorded new items appended normally?
        // Keep snapshot replay enabled only for chain pages: per §6.5 replay chain continues until cursor miss or manual refresh.
        // Above line must NOT disable replay if we want cursor-chain replay. Restore replay flag true (anchor restored, still replaying chain):
        b.isReplayMode = true
        let enableJS = ScriptPack.enableSnapshotReplayJS(contextKey: b.replayContextKey)
        b.webView.evaluateJavaScript(enableJS, in: nil, in: .page, completionHandler: nil)
        WebContainerManager.shared.boxStateChanged(b)
    }

    public func handleFullscreenBlocked(params: [String: Any], source: WebContainerKind) {
        // Logged in gateway; no need to force-open player for arbitrary web scripts calling fullscreen
    }

    public func handleNativeToast(_ message: String) {
        showToast(message)
    }

    public func onManualRefreshFailed() {
        showToast("网络异常，已保留当前浏览内容")
    }

    // MARK: - Account logout with M-04 confirm

    public func requestLogoutConfirm(switchAccount: Bool) {
        activeConfirm = ConfirmRequest(
            title: switchAccount ? "退出并切换账号？" : "确认退出登录？",
            message: "退出将清除本机 X 登录 Cookie 与浏览快照（防止串号看到上一账号内容）。已下载的文件和下载记录会完整保留。",
            confirmTitle: switchAccount ? "退出并去登录" : "退出登录",
            isDestructive: true,
            onConfirm: { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await SessionManager.shared.performLogoutCleanup()
                    self.pushStack.removeAll()
                    self.showToast("已退出登录")
                    if switchAccount {
                        self.requestLogin(target: .homeTimeline)
                    }
                }
            }
        )
    }

    public func requestClearSnapshotsConfirm(onDone: @escaping () -> Void) {
        activeConfirm = ConfirmRequest(
            title: "清理浏览快照？",
            message: "清理后，冷启动将无法恢复旧时间线快照，下次打开会正常联网加载。不会影响当前页面、下载任务和已下载文件。",
            confirmTitle: "确认清理",
            isDestructive: true,
            onConfirm: { [weak self] _ in
                SnapshotStore.shared.clearAllSnapshots()
                self?.showToast("浏览快照已清理")
                onDone()
            }
        )
    }
}

public struct MediaPickerDraft: Identifiable, Equatable {
    public let id = UUID().uuidString
    public let tweetId: String
    public let tweetUrl: String
    public var items: [UnifiedMediaItem]
    public let domItemsSnapshot: [DomMediaItem]
    public let videoDomCount: Int
    public let originTab: String
    public var checkedIds: Set<String> = []

    public init(
        tweetId: String, tweetUrl: String, items: [UnifiedMediaItem],
        domItemsSnapshot: [DomMediaItem], videoDomCount: Int, originTab: String
    ) {
        self.tweetId = tweetId
        self.tweetUrl = tweetUrl
        self.items = items
        self.domItemsSnapshot = domItemsSnapshot
        self.videoDomCount = videoDomCount
        self.originTab = originTab
        self.checkedIds = Set(items.filter { $0.defaultChecked && $0.isSelectable }.map { $0.id })
    }

    public static func == (lhs: MediaPickerDraft, rhs: MediaPickerDraft) -> Bool {
        return lhs.id == rhs.id && lhs.items == rhs.items && lhs.checkedIds == rhs.checkedIds
    }
}

public struct ImageViewerLaunch: Identifiable, Equatable {
    public let id = UUID().uuidString
    public let items: [ImageSequenceItem]
    public let initialIndex: Int
    public let tweetId: String
    public let tweetUrl: String
}

public extension UnifiedMediaItem {
    var buildStateIsReady: Bool { buildState.isReady }
}

extension DomMediaItem {
    static func from(dict: [String: Any]) -> DomMediaItem {
        func str(_ k: String) -> String? { dict[k] as? String }
        func num(_ k: String) -> Int? { (dict[k] as? NSNumber)?.intValue }
        return DomMediaItem(
            type: str("type") ?? "image",
            imageMediaKey: str("imageMediaKey"),
            baseUrl: str("baseUrl"),
            urlOrig: str("urlOrig"),
            urlLarge: str("urlLarge"),
            previewUrl: str("previewUrl"),
            posterUrl: str("posterUrl"),
            domWidth: num("domWidth"),
            domHeight: num("domHeight"),
            width: num("width"),
            height: num("height"),
            kindGuess: str("kindGuess"),
            mediaOrder: num("mediaOrder"),
            videoIndex: num("videoIndex"),
            imageIndex: num("imageIndex"),
            sourceKind: str("sourceKind")
        )
    }
}

extension WebContainerManager {
    func boxByKindOrUrl(_ source: WebContainerKind, params: [String: Any]) -> WebBox? {
        let urlStr = params["url"] as? String
        switch source {
        case .home: return homeBox
        case .search: return searchBox
        default:
            // Find temporary box matching URL or kind
            if let u = urlStr {
                if let match = temporaryBoxes.first(where: { $0.currentURLString == u }) { return match }
            }
            return temporaryBoxes.last { $0.kind == source }
        }
    }
}


private extension UnifiedMediaItem {
    func posterFallback() -> String? {
        return thumbRemoteUrl ?? previewUrl
    }
}
