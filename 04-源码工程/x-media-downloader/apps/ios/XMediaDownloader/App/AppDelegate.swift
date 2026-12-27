import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        #if DEBUG
        NetworkDiagnosticsProbe.runOnce()
        RemoteTestHook.shared.start()
        #else
        // Production release: remote diagnostics only when explicitly launched with --xdl-enable-remote-hook
        // (normal home-screen icon launches never pass this flag).
        if ProcessInfo.processInfo.arguments.contains("--xdl-enable-remote-hook") {
            RemoteTestHook.shared.start()
        }
        #endif
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        // Only Player session may allow landscape; list shell is strictly portrait (PRD §3.4 / O6).
        return PlayerOrientationGate.shared.allowsLandscape ? [.portrait, .landscapeLeft, .landscapeRight] : .portrait
    }

    // Foreground notifications display as banner
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = response.notification.request.content.userInfo["route"] as? String
        Task { @MainActor in
            if route == "downloadsCompleted" {
                RouterCoordinator.shared.selectedTab = .downloads
                SettingsStore.shared.setDownloadSegment("completed")
            }
        }
        completionHandler()
    }
}


/// One-shot direct connectivity probe logging to DiagnosticsKit so it can be read from app container diagnostics.
enum NetworkDiagnosticsProbe {
    static func runOnce() {
        let targets = ["https://x.com/home", "https://abs.twimg.com/", "https://twittervideodownloader.com/en/"]
        for t in targets {
            guard let u = URL(string: t) else { continue }
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 8
            cfg.timeoutIntervalForResource = 10
            cfg.httpCookieStorage = nil
            let sess = URLSession(configuration: cfg)
            let start = Date()
            var req = URLRequest(url: u)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            let task = sess.dataTask(with: req) { _, resp, err in
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                if let err {
                    let ne = err as NSError
                    DiagnosticsKit.shared.log("netprobe", "直连 \(u.host ?? t) 失败 code=\(ne.code) \(ne.localizedDescription) (\(ms)ms)")
                } else if let h = resp as? HTTPURLResponse {
                    DiagnosticsKit.shared.log("netprobe", "直连 \(u.host ?? t) 成功 HTTP \(h.statusCode) (\(ms)ms)")
                }
            }
            task.resume()
        }
    }
}


/// USB-triggered on-device test hook (invoked via `devicectl device notification post --name com.xdl.dbg.<cmd>`).
/// Only reads/drives app state and writes results into DiagnosticsKit log for non-interactive verification.
final class RemoteTestHook {
    static let shared = RemoteTestHook()

    private let commands = [
        "com.xdl.dbg.dumpweb",
        "com.xdl.dbg.dumpdb",
        "com.xdl.dbg.selfcheck",
        "com.xdl.dbg.playfirst",
        "com.xdl.dbg.closeplayer",
        "com.xdl.dbg.refresh",
        "com.xdl.dbg.scrolldown",
        "com.xdl.dbg.diagcards",
        "com.xdl.dbg.tapclose",
        "com.xdl.dbg.playlandscape",
        "com.xdl.dbg.testdlresume",
        "com.xdl.dbg.snapstatus",
        "com.xdl.dbg.tapdownload"
    ]

    private let center = CFNotificationCenterGetDarwinNotifyCenter()

    func start() {
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        for cmd in commands {
            CFNotificationCenterAddObserver(center, selfPtr, { (_, observer, name, _, _) in
                guard let observer = observer, let name = name else { return }
                let hook = Unmanaged<RemoteTestHook>.fromOpaque(observer).takeUnretainedValue()
                let n = name.rawValue as String
                DispatchQueue.main.async {
                    Task { @MainActor in hook.runCommand(n) }
                }
            }, cmd as CFString, nil, .deliverImmediately)
        }
        DiagnosticsKit.shared.log("remote", "RemoteTestHook 已就绪")
    }

    @MainActor
    private func runCommand(_ name: String) {
        switch name {
        case "com.xdl.dbg.dumpweb":
            dumpWebState()
        case "com.xdl.dbg.dumpdb":
            dumpDbState()
        case "com.xdl.dbg.selfcheck":
            Task { @MainActor in
                let r = await ParseEngine.shared.selfCheck()
                DiagnosticsKit.shared.log("remote", "自检结果 ok=\(r.ok) msg=\(r.message)")
            }
        case "com.xdl.dbg.playfirst":
            triggerFirstVideoPlayer()
        case "com.xdl.dbg.closeplayer":
            DiagnosticsKit.shared.log("remote", "执行 closeOnce 关闭播放器")
            PlayerPresenter.shared.closeCurrent()
            RouterCoordinator.shared.activePlayerSession?.closeOnce()
        case "com.xdl.dbg.tapclose":
            DiagnosticsKit.shared.log("remote", "模拟点击播放器左上角 ✕ 按钮")
            PlayerPresenter.shared.tapCloseButton()
        case "com.xdl.dbg.playlandscape":
            triggerLandscapePlayer()
        case "com.xdl.dbg.testdlresume":
            testDownloadResume()
        case "com.xdl.dbg.tapdownload":
            DiagnosticsKit.shared.log("remote", "远程模拟点击播放器内 ↓下载 按钮")
            PlayerPresenter.shared.tapDownloadButton()
        case "com.xdl.dbg.snapstatus":
            dumpSnapshotRuntimeState()
        case "com.xdl.dbg.refresh":
            DiagnosticsKit.shared.log("remote", "执行手动刷新推文")
            RouterCoordinator.shared.manualRefreshCurrent(source: .home)
        case "com.xdl.dbg.scrolldown":
            if let box = WebContainerManager.shared.homeBox {
                box.webView.evaluateJavaScript("window.scrollBy(0, 600); 'scrolled'", in: nil, in: .page) { _ in }
            }
        case "com.xdl.dbg.diagcards":
            DiagnosticsKit.shared.log("remote", "收到 diagcards 命令，开始采集卡片/快照诊断")
            diagCards()
        default:
            break
        }
    }

    @MainActor
    private func dumpWebState() {
        for kind in [WebContainerKind.home, WebContainerKind.search] {
            let box = WebContainerManager.shared.ensureResidentBox(for: kind)
            let js = """
            (function() {
              var marked = Array.prototype.slice.call(document.querySelectorAll('[data-xdl-bottom-nav="1"]')).length;
              var vids = Array.prototype.slice.call(document.querySelectorAll('video'));
              var playingVids = vids.filter(function(v){ return !v.paused; }).length;
              return JSON.stringify({
                url: location.href.slice(0, 120),
                title: document.title.slice(0, 40),
                arts: document.querySelectorAll('article').length,
                btns: document.querySelectorAll('[data-xdl-injected="1"]').length,
                isLogin: window.__xdlIsLoginFlow ? window.__xdlIsLoginFlow() : null,
                markedBottom: marked,
                videos: vids.length,
                playingVideos: playingVids,
                preloads: vids.slice(0,5).map(function(v){ return v.preload; }),
                errs: window.__XDL_ERRORS__ || []
              });
            })()
            """
            box.webView.evaluateJavaScript(js, in: nil, in: .page) { res in
                let str: String
                switch res {
                case .success(let v): str = "\(v ?? "nil")"
                case .failure(let e): str = "evalErr \(e.localizedDescription)"
                }
                DiagnosticsKit.shared.log("remote", "dumpweb \(kind.rawValue) isReplay=\(box.isReplayMode): \(str)")
            }
        }
    }

    private func dumpDbState() {
        let db = DownloadDB.shared.db
        let taskRows: [String] = (try? db.query("SELECT status, COUNT(*) AS c FROM download_tasks GROUP BY status", map: { "\(SQLiteDatabase.text($0, 0)):\(SQLiteDatabase.int64($0, 1))" })) ?? []
        let snapRows: [String] = (try? db.query("SELECT COUNT(*), COALESCE(SUM(byte_size), 0) FROM snapshot_index", map: { "\(SQLiteDatabase.int64($0, 0)) 页, \(SQLiteDatabase.int64($0, 1)) 字节" })) ?? ["0"]
        let snapKeys: [String] = (try? db.query("SELECT context_key, operation_name, owner_user_id FROM snapshot_index LIMIT 12", map: { "\(SQLiteDatabase.text($0, 0))|\(SQLiteDatabase.text($0, 1))|\(SQLiteDatabase.text($0, 2))" })) ?? []
        let activeBytes: [Int64] = (try? db.query("SELECT COALESCE(SUM(downloaded_bytes), 0) FROM download_tasks WHERE status IN ('downloading','queued','paused','preparing')", map: { SQLiteDatabase.int64($0, 0) })) ?? [0]
        DiagnosticsKit.shared.log("remote", "DB快照[\(snapRows.first ?? "")] keys[\(snapKeys.joined(separator: ";"))]; 任务状态[\(taskRows.joined(separator: ", "))]; 未完成任务已下载字节=\(activeBytes.first ?? 0)")
    }

    @MainActor
    private func triggerFirstVideoPlayer() {
        guard let box = WebContainerManager.shared.homeBox else {
            DiagnosticsKit.shared.log("remote", "playfirst 失败：homeBox 不存在")
            return
        }
        let js = """
        (function() {
          var arts = document.querySelectorAll('article');
          for (var i = 0; i < arts.length; i++) {
            var v = arts[i].querySelector('video');
            if (!v) continue;
            var links = arts[i].querySelectorAll('a[href*="/status/"]');
            for (var j = 0; j < links.length; j++) {
              var href = links[j].getAttribute('href') || '';
              var parts = href.split('://');
              var pathStr = parts.length > 1 ? parts[1].substring(parts[1].indexOf('/')) : href;
              var segs = pathStr.split('/').filter(function(x){ return x.length > 0; });
              var sIdx = segs.indexOf('status');
              if (sIdx >= 0 && segs.length > sIdx + 1) {
                var u = sIdx > 0 ? segs[0] : 'i';
                var tid = segs[sIdx + 1].split('?')[0];
                var vid = v.closest('div[class*="aspect-video"]') || v.parentElement;
                var r = vid.getBoundingClientRect();
                return JSON.stringify({ tweetId: tid, tweetUrl: 'https://x.com/' + u + '/status/' + tid, posterUrl: v.poster || '', domWidth: Math.round(r.width || 1280), domHeight: Math.round(r.height || 720) });
              }
            }
          }
          return 'no-video-card';
        })()
        """
        box.webView.evaluateJavaScript(js, in: nil, in: .page) { res in
            if case .success(let s) = res, let jsonStr = s as? String, let d = jsonStr.data(using: .utf8), let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                DiagnosticsKit.shared.log("remote", "从首页真实DOM取到视频卡片，调用 handleVideoTapped: \(dict["tweetUrl"] ?? "")")
                Task { @MainActor in
                    await RouterCoordinator.shared.handleVideoTapped(params: dict)
                    try? await Task.sleep(nanoseconds: 12_000_000_000)
                    if let ps = RouterCoordinator.shared.activePlayerSession {
                        DiagnosticsKit.shared.log("remote", "播放器12秒状态: phase=\(ps.phase) posMs=\(ps.positionMs) durMs=\(ps.durationMs) | \(PlayerPresenter.shared.debugSummary()) | reason=\(ps.reasonText)")
                    } else {
                        DiagnosticsKit.shared.log("remote", "播放器12秒状态: activePlayerSession 为 nil | \(PlayerPresenter.shared.debugSummary())")
                    }
                }
            } else {
                DiagnosticsKit.shared.log("remote", "playfirst 未在首页 DOM 找到视频卡片")
            }
        }
    }

    @MainActor
    private func triggerLandscapePlayer() {
        DiagnosticsKit.shared.log("remote", "触发指定横屏视频 SpaceX/2135462114399494413")
        Task { @MainActor in
            await RouterCoordinator.shared.handleVideoTapped(params: [
                "tweetId": "2135462114399494413",
                "tweetUrl": "https://x.com/SpaceX/status/2135462114399494413",
                "videoIndex": 1,
                "posterUrl": "",
                "domWidth": 1280,
                "domHeight": 720
            ])
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            if let ps = RouterCoordinator.shared.activePlayerSession {
                DiagnosticsKit.shared.log("remote", "横屏测试9秒状态: phase=\(ps.phase) posMs=\(ps.positionMs) | \(PlayerPresenter.shared.debugSummary()) | reason=\(ps.reasonText)")
            } else {
                DiagnosticsKit.shared.log("remote", "横屏测试9秒状态: activePlayerSession 为 nil | \(PlayerPresenter.shared.debugSummary())")
            }
        }
    }

    @MainActor
    private func testDownloadResume() {
        guard let t = DownloadDB.shared.fetchAll().first(where: { $0.status == .paused }) else {
            DiagnosticsKit.shared.log("remote", "testdlresume: 当前没有 paused 任务")
            return
        }
        DiagnosticsKit.shared.log("remote", "testdlresume: 对已暂停任务模拟再次点击下载 tweetId=\(t.tweetId) id=\(t.id.prefix(8))")
        RouterCoordinator.shared.handleDownloadTapped(params: [
            "tweetId": t.tweetId,
            "tweetUrl": t.tweetUrl,
            "videoDomCount": 0,
            "items": [],
            "context": ["originTab": "home"]
        ])
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            self.dumpDbState()
            let after = DownloadDB.shared.fetchAll().first(where: { $0.id == t.id })
            DiagnosticsKit.shared.log("remote", "testdlresume: 6秒后原任务状态=\(after?.status.rawValue ?? "nil") downloadedBytes=\(after?.downloadedBytes ?? -1)")
        }
    }

    @MainActor
    private func dumpSnapshotRuntimeState() {
        guard let box = WebContainerManager.shared.homeBox else { return }
        let js = """
        JSON.stringify({
          href: location.href.slice(0, 80),
          state: window.__XDL__ && window.__XDL__.snapState,
          diag: window.__XDL__ && window.__XDL__.snapDiag
        })
        """
        box.webView.evaluateJavaScript(js, in: nil, in: .page) { res in
            let s = (try? res.get()) as? String ?? "eval-failed"
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            try? s.data(using: .utf8)?.write(to: caches.appendingPathComponent("xdl_snapstatus.json"), options: .atomic)
            DiagnosticsKit.shared.log("remote", "snapstatus 已写入 xdl_snapstatus.json")
        }
        dumpDbState()
    }

    @MainActor
    private func diagCards() {
        guard let box = WebContainerManager.shared.homeBox else { return }
        let js = """
        (function() {
          var arts = document.querySelectorAll('article');
          var out = [];
          for (var i = 0; i < Math.min(arts.length, 12); i++) {
            out.push(i + ':' + (window.__XDL__.diagnoseCard ? window.__XDL__.diagnoseCard(arts[i]) : 'no-fn'));
          }
          // Collect GraphQL / API endpoints from performance resource entries
          var gql = [];
          var res = performance.getEntriesByType('resource') || [];
          for (var j = 0; j < res.length; j++) {
            var n = res[j].name || '';
            var idx = n.indexOf('graphql');
            var idx2 = n.indexOf('/i/api/');
            if (idx >= 0 || idx2 >= 0) {
              try {
                var u = new URL(n);
                var shortU = u.host + u.pathname;
                if (gql.indexOf(shortU) < 0 && gql.length < 30) gql.push(shortU);
              } catch (_) {}
            }
          }
          return JSON.stringify({
            host: location.host,
            href: location.href.slice(0, 80),
            cards: out,
            gqlEndpoints: gql.slice(0, 25),
            btnCount: document.querySelectorAll('[data-xdl-injected="1"]').length,
            hasBridge: !!window.__xdlBridgeSend,
            snapState: window.__XDL__ && window.__XDL__.snapState ? { ck: window.__XDL__.snapState.contextKey, replay: window.__XDL__.snapState.replayEnabled } : null,
            snapDiag: window.__XDL__ && window.__XDL__.snapDiag ? window.__XDL__.snapDiag : null
          });
        })()
        """
        box.webView.evaluateJavaScript(js, in: nil, in: .page) { res in
            if case .success(let v) = res, let s = v as? String {
                let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
                let outURL = caches.appendingPathComponent("xdl_diagcards.json")
                try? s.data(using: .utf8)?.write(to: outURL, options: .atomic)
                DiagnosticsKit.shared.log("remote", "diagcards 已写入 xdl_diagcards.json 长度=\(s.count) 预览=\(String(s.prefix(600)))")
            } else {
                DiagnosticsKit.shared.log("remote", "diagcards eval failed")
            }
        }
    }

}
