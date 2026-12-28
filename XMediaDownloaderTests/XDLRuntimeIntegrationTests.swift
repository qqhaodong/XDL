import XCTest
import UIKit
import WebKit
@testable import XMediaDownloader
import MobileVLCKit

/// Runtime integration tests executed inside the host app on an iOS Simulator runtime.
/// Verifies real MobileVLCKit (VLC) playback and in-app WebView script injection -> bridge -> native player routing.
@MainActor
final class XDLRuntimeIntegrationTests: XCTestCase {

    private final class SearchNavigationProbe: NSObject, WKNavigationDelegate {
        var requestedURL: URL?

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            requestedURL = navigationAction.request.url
            decisionHandler(.cancel) // Verify the actual WebKit request without contacting X.
        }
    }

    func testSearchResetOpensExploreWithoutReusingResultAnchor() async throws {
        let manager = WebContainerManager.shared
        let box = WebBox(kind: .search, webView: WKWebView(), rootURL: try XCTUnwrap(URL(string: AppConstants.exploreRoot)),
                         bridge: nil, isResident: true, manager: manager)
        let probe = SearchNavigationProbe()
        box.webView.navigationDelegate = probe
        defer {
            box.manualRefreshTimeoutWorkItem?.cancel()
            box.detachAndDestroy()
        }
        box.currentURLString = "https://x.com/search?q=swift&f=live"
        box.contextKey = "search:live:swift"
        box.isReplayMode = true
        box.replayContextKey = box.contextKey
        box.replayAnchor = ("123", 8, 650)
        box.anchorTweetId = "123"
        box.anchorOffsetY = 8
        box.scrollTop = 650

        let db = DownloadDB.shared.db
        try db.run("SAVEPOINT search_reset")
        do {
            defer { try? db.execScript("ROLLBACK TO search_reset; RELEASE search_reset;") }
            manager.saveSessionState(for: box)
            manager.manualRefresh(box: box) { _ in }
            XCTAssertFalse(box.isReplayMode)
            XCTAssertNil(box.replayAnchor)
            XCTAssertEqual(box.replayContextKey, "")
            XCTAssertEqual(box.displayTitle, "搜索")
            let saved = try db.query("""
                SELECT last_url FROM web_session_state WHERE tab_id='explore' AND snapshot_context_key='explore:default'
                AND coalesce(anchor_tweet_id, '')='' AND anchor_offset_y=0 AND scroll_top=0
                """) { SQLiteDatabase.text($0, 0) }
            XCTAssertEqual(saved, ["https://x.com/explore"])
        }
        for _ in 0..<100 where probe.requestedURL == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(probe.requestedURL?.absoluteString, "https://x.com/explore")
    }

    func testPlayerToggleCanRecognizeAlongsideVLCSingleTap() throws {
        let session = PlayerSession(items: [], initialVideoIndex: 1)
        let player = PlayerViewController(session: session, onClosed: {})
        defer { player.closeOnce() }
        let taps = (player.view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
        let toggle = try XCTUnwrap(taps.first { $0.delegate === player && $0.numberOfTapsRequired == 1 })
        let seek = try XCTUnwrap(taps.first { $0.delegate === player && $0.numberOfTapsRequired == 2 })
        // VLC adds a single tap to the player's root view after the first video frame.
        let videoTap = UITapGestureRecognizer()
        player.view.addGestureRecognizer(videoTap)
        XCTAssertTrue(player.gestureRecognizer(toggle, shouldRecognizeSimultaneouslyWith: videoTap))
        XCTAssertFalse(player.gestureRecognizer(toggle, shouldRecognizeSimultaneouslyWith: seek))
        XCTAssertFalse(player.gestureRecognizer(seek, shouldRecognizeSimultaneouslyWith: videoTap))
        let child = UIView()
        player.view.addSubview(child)
        child.addGestureRecognizer(videoTap)
        XCTAssertFalse(player.gestureRecognizer(toggle, shouldRecognizeSimultaneouslyWith: videoTap))
    }

    private final class PlayerTouch: UITouch {
        var count = 1
        override var tapCount: Int { count }
    }

    func testHiddenPlayerControlsClaimTheWholeTapSequence() throws {
        let session = PlayerSession(items: [], initialVideoIndex: 1)
        session.controlsVisible = false
        let player = PlayerViewController(session: session, onClosed: {})
        defer { player.closeOnce() }
        let taps = (player.view.gestureRecognizers ?? []).compactMap { $0 as? UITapGestureRecognizer }
        let toggle = try XCTUnwrap(taps.first { $0.delegate === player && $0.numberOfTapsRequired == 1 })
        let seek = try XCTUnwrap(taps.first { $0.delegate === player && $0.numberOfTapsRequired == 2 })
        let touch = PlayerTouch()
        XCTAssertTrue(player.gestureRecognizer(toggle, shouldReceive: touch))
        XCTAssertFalse(player.gestureRecognizer(seek, shouldReceive: touch))

        session.controlsVisible = true
        for count in 2...4 {
            touch.count = count
            XCTAssertFalse(player.gestureRecognizer(toggle, shouldReceive: touch))
            XCTAssertFalse(player.gestureRecognizer(seek, shouldReceive: touch))
        }
        touch.count = 1
        XCTAssertTrue(player.gestureRecognizer(toggle, shouldReceive: touch))
        XCTAssertTrue(player.gestureRecognizer(seek, shouldReceive: touch))
    }

    // Keep the test records isolated from any existing simulator downloads.
    private func withDownloadFixture(kind: MediaKind, test: (UnifiedMediaItem) async throws -> Void) async throws {
        let router = RouterCoordinator.shared
        router.start()
        let auto = SettingsStore.shared.settings.autoDownload
        SettingsStore.shared.setAutoDownload(false)
        let tid = String(UInt64.random(in: 1_000_000_000_000_000_000...9_999_999_999_999_999_999))
        defer {
            router.activeConfirm = nil
            router.mediaPickerDraft = nil
            router.dismissToast()
            let ids = DownloadDB.shared.fetchAll().filter { $0.tweetId == tid }.map { $0.id }
            DownloadScheduler.shared.pause(ids: ids)
            DownloadDB.shared.delete(ids: ids)
            DownloadScheduler.shared.refreshFromDB()
            SettingsStore.shared.setAutoDownload(auto)
        }
        let image = kind == .image
        try await test(UnifiedMediaItem(
            id: UUID().uuidString, tweetId: tid, tweetUrl: "https://x.com/i/status/\(tid)", kind: kind,
            videoIndex: image ? nil : 1, imageIndex: image ? 1 : nil, imageMediaKey: image ? "photo" : nil,
            mediaOrder: 1, quality: image ? "orig" : "1280x720", qualityLabel: image ? "原图" : "720P",
            format: image ? "jpg" : "mp4", width: 1280, height: 720,
            remoteUrl: image ? "https://pbs.twimg.com/media/photo?format=jpg&name=orig" : "https://video.twimg.com/example.mp4",
            thumbRemoteUrl: nil, previewUrl: nil, urlLarge: nil, sourceKind: .selfMedia, originTab: "home",
            durationSec: nil, buildState: .ready, inActiveQueue: false, downloadedBefore: false, defaultChecked: true
        ))
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out waiting for download UI")
    }

    func testTweetRedownloadWaitsForConfirmationAndPreservesOriginal() async throws {
        try await withDownloadFixture(kind: .image) { item in
            let router = RouterCoordinator.shared
            let db = DownloadDB.shared
            let params: [String: Any] = [
                "tweetId": item.tweetId, "tweetUrl": item.tweetUrl,
                "items": [["type": "image", "urlOrig": item.remoteUrl]]
            ]
            func records() -> [DownloadTask] { db.fetchAll().filter { $0.tweetId == item.tweetId } }
            router.handleDownloadTapped(params: params)
            try await self.waitUntil { !records().isEmpty }
            let original = try XCTUnwrap(records().first)
            XCTAssertNil(router.activeConfirm)
            try db.markCompleted(id: original.id, completedAt: Date(), destType: "iosPhotos", destRef: "original", fileSizeSaved: 10)

            router.handleDownloadTapped(params: params)
            try await self.waitUntil { router.activeConfirm != nil }
            XCTAssertEqual(router.activeConfirm?.confirmTitle, "再次下载")
            XCTAssertTrue(router.handleBack())
            XCTAssertNil(router.activeConfirm)
            XCTAssertEqual(records().map { $0.id }, [original.id])

            router.handleDownloadTapped(params: params)
            try await self.waitUntil { router.activeConfirm != nil }
            let confirm = try XCTUnwrap(router.activeConfirm)
            router.activeConfirm = nil
            confirm.onConfirm(false)
            XCTAssertEqual(records().count, 2)
            XCTAssertEqual(db.fetch(id: original.id)?.destRef, "original")
            XCTAssertEqual(records().filter { $0.status == .paused }.count, 1)
        }
    }

    func testPickerRedownloadChecksCurrentHistoryAndOnlySelectedItems() async throws {
        try await withDownloadFixture(kind: .video) { item in
            let router = RouterCoordinator.shared
            let db = DownloadDB.shared
            var other = item
            other.id = UUID().uuidString
            other.quality = "1920x1080"
            other.remoteUrl = "https://video.twimg.com/other.mp4"
            let draft = MediaPickerDraft(tweetId: item.tweetId, tweetUrl: item.tweetUrl, items: [item, other],
                                         domItemsSnapshot: [], videoDomCount: 2, originTab: "home")
            router.mediaPickerDraft = draft
            // The draft predates completion. Its downloadedBefore flag is stale.
            _ = try self.completedTask(for: item)
            router.confirmMediaPicker(draft.checkedIds)
            XCTAssertTrue(router.activeConfirm?.message.contains("1 项已下载过") == true)
            XCTAssertTrue(router.handleBack())
            XCTAssertEqual(router.mediaPickerDraft, draft)
            XCTAssertFalse(db.activeDedupeKeys().contains(other.dedupeKey))

            router.confirmMediaPicker([other.id])
            XCTAssertNil(router.activeConfirm)
            XCTAssertNil(router.mediaPickerDraft)
            XCTAssertTrue(db.activeDedupeKeys().contains(other.dedupeKey))
            XCTAssertFalse(db.activeDedupeKeys().contains(item.dedupeKey))

            // A paused copy takes precedence over a completed record.
            _ = try db.enqueueBatch(items: [item], createdAt: Date(), autoDownload: false, originUserId: "")
            var result: BatchEnqueueResult?
            router.requestDownload([item]) { result = $0 }
            XCTAssertNil(router.activeConfirm)
            XCTAssertEqual(result?.addedTasks.count, 0)
        }
    }

    private func completedTask(for item: UnifiedMediaItem) throws -> DownloadTask {
        let db = DownloadDB.shared
        let batch = try db.enqueueBatch(items: [item], createdAt: Date(), autoDownload: false, originUserId: "")
        let task = try XCTUnwrap(batch.addedTasks.first)
        try db.markCompleted(id: task.id, completedAt: Date(), destType: "fixture", destRef: "original", fileSizeSaved: 10)
        return try XCTUnwrap(db.fetch(id: task.id))
    }

    func testFullScreenMediaRedownloadPresentsAlertBeforeEnqueue() async throws {
        let root = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
            .first { $0.isKeyWindow && $0.windowLevel == .normal }?.rootViewController)

        for kind in [MediaKind.image, .video] {
            try await withDownloadFixture(kind: kind) { item in
                let task = try self.completedTask(for: item)
                let controller: UIViewController
                let tapDownload: () -> Void
                if kind == .image {
                    // Simulate swiping to a photo from a different tweet in the downloaded gallery.
                    let photo = ImageSequenceItem(urlOrig: task.remoteUrl, urlLarge: "", previewUrl: "",
                                                  imageMediaKey: "photo", imageIndex: 1, mediaOrder: 1, sourceTask: task)
                    let viewer = ImageViewerViewController(items: [photo], initialIndex: 0, tweetId: "other",
                                                           tweetUrl: "", onClosed: {}, onToast: { _ in })
                    controller = viewer
                    let button = try XCTUnwrap(viewer.view.subviews.compactMap { $0 as? UIButton }
                        .first { $0.accessibilityLabel == "下载当前原图" })
                    tapDownload = { button.sendActions(for: .touchUpInside) }
                } else {
                    let video = PlayerItem(title: "测试视频", videoIndex: 1, width: 1280, height: 720,
                                           posterUrl: nil, localTask: task, tweetId: task.tweetId, tweetUrl: "")
                    let player = PlayerViewController(session: PlayerSession(items: [video], initialVideoIndex: 1), onClosed: {})
                    controller = player
                    tapDownload = { player.simulateDownloadButtonTap() }
                }
                await withCheckedContinuation { continuation in
                    root.present(controller, animated: false) { continuation.resume() }
                }
                defer { if root.presentedViewController === controller { root.dismiss(animated: false) } }
                tapDownload()
                try await self.waitUntil { controller.presentedViewController is UIAlertController }
                let alert = try XCTUnwrap(controller.presentedViewController as? UIAlertController, kind.rawValue)
                XCTAssertEqual(alert.actions.map { $0.title }, ["取消", "再次下载"])
                XCTAssertEqual(alert.actions.first?.style, .cancel)
                XCTAssertFalse(DownloadDB.shared.activeDedupeKeys().contains(item.dedupeKey))
                try await self.waitUntil { !alert.isBeingPresented && alert.view.window != nil }
                await withCheckedContinuation { continuation in
                    alert.dismiss(animated: false) { continuation.resume() }
                }
                XCTAssertTrue(root.presentedViewController === controller)
                await withCheckedContinuation { continuation in
                    root.dismiss(animated: false) { continuation.resume() }
                }
            }
        }
    }

    final class PlaybackObserver: NSObject, VLCMediaPlayerDelegate {
        var didPlay = false
        var errorText: String?
        func mediaPlayerStateChanged(_ aNotification: Notification) {
            if let mp = aNotification.object as? VLCMediaPlayer {
                if mp.isPlaying || mp.state == .playing {
                    didPlay = true
                }
                if mp.state == .error {
                    errorText = "VLCMediaPlayer reported .error state"
                }
            }
        }
    }

    func testMobileVLCKitEnginePlaysRealCdnVideo() async throws {
        // Get a fresh real CDN MP4 direct URL from the built-in in-process ParseEngine
        let bundle = try await ParseEngine.shared.parse(tweetUrl: "https://x.com/SpaceX/status/2135462114399494413", refresh: true)
        guard let firstGroup = bundle.groups.first, let best = firstGroup.best else {
            XCTFail("ParseEngine returned no video groups for test tweet")
            return
        }
        let url = URL(string: best.url)!
        XCTAssertTrue(url.absoluteString.hasPrefix("https://video.twimg.com/"))

        let player = VLCMediaPlayer()
        let hostView = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        player.drawable = hostView

        let obs = PlaybackObserver()
        player.delegate = obs

        // CDN options: regular UA, NO cross-site Referer (mirrors PlayerViewController configuration)
        let media = VLCMedia(url: url)
        media.addOption("--network-caching=1500")
        media.addOption("--http-referrer=")
        player.media = media

        player.play()

        let deadline = Date().addingTimeInterval(25)
        // VLC can report playing before its video output finishes attaching on the main thread.
        // Wait for playback to advance so teardown doesn't race that attachment.
        while Date() < deadline && (!obs.didPlay || player.time.intValue <= 0) && obs.errorText == nil {
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        let playing = player.isPlaying || obs.didPlay
        let positionMs = player.time.intValue
        print("VLCMediaPlayer state=\(player.state.rawValue) isPlaying=\(player.isPlaying) timeMs=\(positionMs)")
        XCTAssertTrue(playing, "MobileVLCKit should actually play the CDN stream (error=\(obs.errorText ?? "none"))")

        player.stop()
        player.media = nil
    }

    func testResidentWebViewInjectsButtonsOn2026DomAndBridgeOpensNativePlayer() async throws {
        // Initialize RouterCoordinator so WebContainerManager.actionDelegate is bound
        RouterCoordinator.shared.start()

        let mgr = WebContainerManager.shared
        let box = mgr.ensureResidentBox(for: .home)

        // Attach WebView into a real window hierarchy so WebKit executes scripts normally
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(box.webView)
        box.webView.frame = window.bounds
        window.isHidden = true // keep app UI untouched; WKWebView still renders offscreen in window

        // 2026 X DOM shape (no <time>, no reply testid; Tailwind aspect-video and /photo/ links)
        let mockHTML = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>X</title></head>
        <body style="margin:0;font-family:-apple-system">
          <main role="main" id="timeline"></main>
          <script>
            function addCard(id) {
              var a = document.createElement('article'); a.className = 'flex flex-col gap-1';
              a.innerHTML =
                '<div><a href="https://m.x.com/SomeUser/status/' + id + '"><span>12m</span></a></div>' +
                '<div>Hello ' + id + '</div>' +
                '<div class="relative aspect-video h-full w-full"><video poster="https://pbs.twimg.com/amplify_video_thumb/' + id + '/img/p.jpg" width="300" height="170" playsinline></video></div>' +
                '<div role="group" style="height:40px;display:flex;justify-content:space-between;">' +
                '<a href="https://m.x.com/SomeUser/status/' + id + '" class="x-engagement-button" aria-label="回复">R</a>' +
                '<a href="https://m.x.com/SomeUser/status/' + id + '" class="x-engagement-button" aria-label="转帖">RT</a>' +
                '<a href="https://m.x.com/SomeUser/status/' + id + '" class="x-engagement-button" aria-label="喜欢">L</a>' +
                '</div>';
              document.getElementById('timeline').appendChild(a);
            }
            setTimeout(function(){ addCard('2131794819584491979'); }, 150);
          </script>
        </body></html>
        """
        // Base URL on x.com (scheme https + trusted host) so bridge origin check passes
        box.webView.loadHTMLString(mockHTML, baseURL: URL(string: "https://x.com/home"))

        // Wait until injected buttons appear
        var btnCount = 0
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            let n: Int? = await withCheckedContinuation { cont in
                box.webView.evaluateJavaScript("document.querySelectorAll('[data-xdl-injected=\"1\"]').length", in: nil, in: .page) { res in
                    if case .success(let v) = res { cont.resume(returning: v as? Int) } else { cont.resume(returning: nil) }
                }
            }
            if let n {
                btnCount = n
                if btnCount > 0 { break }
            }
        }
        if btnCount == 0 {
            let info: String = await withCheckedContinuation { cont in
                box.webView.evaluateJavaScript("(location.href + '|err=' + JSON.stringify(window.__XDL_ERRORS__||[]) + '|arts=' + document.querySelectorAll('article').length + '|isLogin=' + window.__xdlIsLoginFlow())", in: nil, in: .page) { res in
                    if case .success(let v) = res { cont.resume(returning: "\(v ?? "")") } else { cont.resume(returning: "eval-fail") }
                }
            }
            print("WEBVIEW_DEBUG_ON_FAIL:", info)
        }
        XCTAssertGreaterThanOrEqual(btnCount, 1, "2026 DOM article must receive injected download button")

        // Ensure bridge.delegate is non-nil now
        XCTAssertNotNil(WebContainerManager.shared.actionDelegate, "actionDelegate must be set on WebContainerManager")

        // Call RouterCoordinator handler directly (same entry point BridgeGateway invokes on media.videoTapped)
        await RouterCoordinator.shared.handleVideoTapped(params: [
            "tweetId": "2131794819584491979",
            "tweetUrl": "https://x.com/SomeUser/status/2131794819584491979",
            "videoIndex": 1,
            "posterUrl": "https://pbs.twimg.com/amplify_video_thumb/1.jpg",
            "domWidth": 1280,
            "domHeight": 720
        ])

        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNotNil(RouterCoordinator.shared.activePlayerSession, "media.videoTapped handler must open native player session")

        // Clean up player session via closeOnce and detach test window
        RouterCoordinator.shared.activePlayerSession?.closeOnce()
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertNil(RouterCoordinator.shared.activePlayerSession, "closeOnce on modal player must clear activePlayerSession")
        box.webView.removeFromSuperview()
    }

    func testPlayerPresenterFullScreenModalCloseButtonAndLandscapeDeclaration() async throws {
        let orientations = Bundle.main.object(forInfoDictionaryKey: "UISupportedInterfaceOrientations") as? [String] ?? []
        XCTAssertTrue(orientations.contains("UIInterfaceOrientationLandscapeLeft"), "Info.plist must declare landscape for player geometry updates")
        XCTAssertTrue(orientations.contains("UIInterfaceOrientationLandscapeRight"), "Info.plist must declare landscapeRight")

        RouterCoordinator.shared.start()
        let item = PlayerItem(
            title: "横屏回归测试",
            videoIndex: 1,
            width: 1280,
            height: 720,
            posterUrl: nil,
            tweetId: "2131794819584491979",
            tweetUrl: "https://x.com/i/status/2131794819584491979"
        )
        RouterCoordinator.shared.openPlayer(items: [item], initialVideoIndex: 1)

        var waitTicks = 0
        while waitTicks < 40 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if PlayerPresenter.shared.isPresented { break }
            waitTicks += 1
        }
        XCTAssertNotNil(RouterCoordinator.shared.activePlayerSession)
        XCTAssertTrue(PlayerPresenter.shared.isPresented, "Player must be presented as a fullScreen modal over key window")
        XCTAssertFalse(PlayerOrientationGate.shared.allowsLandscape, "Landscape gate must stay off on open even for 1280x720 video (manual landscape only)")
        XCTAssertEqual(RouterCoordinator.shared.activePlayerSession?.landscapeMode, false, "Wide video must start in portrait")
        RouterCoordinator.shared.activePlayerSession?.toggleManualOrientation()
        XCTAssertTrue(PlayerOrientationGate.shared.allowsLandscape, "Manual toggle must enable landscape gate")
        XCTAssertEqual(RouterCoordinator.shared.activePlayerSession?.landscapeMode, true)
        try await Task.sleep(nanoseconds: 800_000_000)
        RouterCoordinator.shared.activePlayerSession?.toggleManualOrientation()
        XCTAssertFalse(PlayerOrientationGate.shared.allowsLandscape, "Second manual toggle must return to portrait")
        try await Task.sleep(nanoseconds: 800_000_000)

        // Exercise the real UIButton close action (✕)
        PlayerPresenter.shared.tapCloseButton()
        var closeTicks = 0
        while closeTicks < 30 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if RouterCoordinator.shared.activePlayerSession == nil && !PlayerPresenter.shared.isPresented { break }
            closeTicks += 1
        }
        XCTAssertNil(RouterCoordinator.shared.activePlayerSession, "Tapping ✕ must clear activePlayerSession")
        XCTAssertFalse(PlayerPresenter.shared.isPresented, "Tapping ✕ must dismiss player modal")
        XCTAssertFalse(PlayerOrientationGate.shared.allowsLandscape, "Landscape gate must be restored to portrait on close")
    }

    func testPlayerDownloadButtonStartsDownloadImmediatelyEvenWhenAutoDownloadOff() async throws {
        RouterCoordinator.shared.start()
        DownloadScheduler.shared.startIfNeeded()
        let originalAuto = SettingsStore.shared.settings.autoDownload
        SettingsStore.shared.setAutoDownload(false)
        defer { SettingsStore.shared.setAutoDownload(originalAuto) }

        let tid = "2135462114399494413"
        let preExisting = Set(DownloadDB.shared.fetchAll().filter { $0.tweetId == tid }.map { $0.id })
        var createdIds: [String] = []
        defer {
            createdIds = DownloadDB.shared.fetchAll().map { $0.id }.filter { !preExisting.contains($0) && DownloadDB.shared.fetch(id: $0)?.tweetId == tid }
            DownloadScheduler.shared.pause(ids: createdIds)
            DownloadDB.shared.delete(ids: createdIds)
            RouterCoordinator.shared.activePlayerSession?.closeOnce()
        }

        let item = PlayerItem(
            title: "SpaceX 横屏",
            videoIndex: 1,
            width: 1280,
            height: 720,
            posterUrl: nil,
            quality: "best",
            tweetId: tid,
            tweetUrl: "https://x.com/SpaceX/status/\(tid)"
        )
        RouterCoordinator.shared.openPlayer(items: [item], initialVideoIndex: 1)

        var ticks = 0
        while ticks < 40 {
            try await Task.sleep(nanoseconds: 100_000_000)
            if PlayerPresenter.shared.isPresented { break }
            ticks += 1
        }
        XCTAssertTrue(PlayerPresenter.shared.isPresented)

        // Locate download button & toast label inside the presented player VC hierarchy
        guard let presenterRoot = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow && $0.windowLevel == .normal })?.rootViewController else {
            XCTFail("No key window root VC"); return
        }
        var topVC = presenterRoot
        while let p = topVC.presentedViewController { topVC = p }
        guard let dlBtn = topVC.view.viewWithTag(8801) as? UIButton else {
            XCTFail("Player download button (tag 8801) must exist in hierarchy"); return
        }
        XCTAssertFalse(dlBtn.isHidden)
        XCTAssertEqual(dlBtn.title(for: .normal), "↓ 下载")

        PlayerPresenter.shared.tapDownloadButton()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(topVC.view.viewWithTag(8803)?.alpha ?? 0 > 0.5, "In-player toast feedback should be visible right after tapping download")

        // Poll DB for newly created task to reach active download state (not paused)
        var foundActive = false
        var lastStatus = "none"
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline && !foundActive {
            try await Task.sleep(nanoseconds: 500_000_000)
            let tasks = DownloadDB.shared.fetchAll().filter { $0.tweetId == tid && !preExisting.contains($0.id) }
            for t in tasks {
                lastStatus = "\(t.status.rawValue)/\(t.pauseReason?.rawValue ?? "-")"
                if [.queued, .downloading, .saving, .completed, .pendingAuth].contains(t.status) && t.pauseReason != .autoStartOff {
                    foundActive = true
                }
            }
        }
        XCTAssertTrue(foundActive, "Player download button must start actual download even with autoDownload=false; lastStatus=\(lastStatus)")
    }
}
