import XCTest
import UIKit
import WebKit
@testable import XMediaDownloader
import MobileVLCKit

/// Runtime integration tests executed inside the host app on an iOS Simulator runtime.
/// Verifies real MobileVLCKit (VLC) playback and in-app WebView script injection -> bridge -> native player routing.
@MainActor
final class XDLRuntimeIntegrationTests: XCTestCase {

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
        while Date() < deadline && !obs.didPlay && obs.errorText == nil {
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
