import Foundation

public enum ScriptPack {
    /// Explicit load order: bridge adapter first, tweet-dom before media-hook & nav-guard.
    public static let businessScriptNames: [String] = [
        "00-bridge-adapter.js",
        "10-css-guard.js",
        "20-tweet-dom.js",
        "30-media-hook.js",
        "40-snapshot-hook.js",
        "50-anchor.js",
        "15-nav-guard.js"
    ]

    /// Minimal safe bridge bundle for P-05 login pages (bridge needed only for route/login detection, NO download scripts).
    public static let loginPageScripts: [String] = [
        "00-bridge-adapter.js"
    ]

    public static func loadScript(_ fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        let base = (fileName as NSString).deletingPathExtension
        if let url = Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Scripts"),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            return s
        }
        if let url = Bundle.main.url(forResource: base, withExtension: ext),
           let s = try? String(contentsOf: url, encoding: .utf8) {
            return s
        }
        DiagnosticsKit.shared.log("script", "未找到注入脚本资源 \(fileName)")
        return ""
    }

    public static func combinedBundle(names: [String]) -> String {
        var parts: [String] = []
        for name in names {
            let src = loadScript(name)
            let safeName = name.replacingOccurrences(of: "'", with: "")
            // Fault isolation: one script's runtime error must NEVER prevent subsequent scripts from executing
            parts.append("""
            /* === \(name) === */
            try {
            \(src)
            } catch (__xdlScriptErr) {
              try { window.__XDL_ERRORS__ = window.__XDL_ERRORS__ || []; window.__XDL_ERRORS__.push('\(safeName): ' + String(__xdlScriptErr && __xdlScriptErr.message || __xdlScriptErr)); if (window.console) console.error('[XDL] script error \(safeName):', __xdlScriptErr); } catch (_) {}
            }
            """)
        }
        parts.append("""
        (function() {
          function applyInset() {
            if (window.__xdlSetBottomInset) window.__xdlSetBottomInset(14, 0);
          }
          applyInset();
          setTimeout(applyInset, 600);
          function runUiGuards() {
            try { if (window.__xdlApplyCssGuard) window.__xdlApplyCssGuard(); } catch (_) {}
            try { if (window.__xdlRescanDownloadButtons) window.__xdlRescanDownloadButtons(); } catch (_) {}
          }
          window.addEventListener('DOMContentLoaded', runUiGuards, { once: true });
          setTimeout(runUiGuards, 300);
          setTimeout(runUiGuards, 1200);
          setTimeout(runUiGuards, 3000);
        })();
        """)
        return parts.joined(separator: "\n\n")
    }

    public static var businessBundle: String { combinedBundle(names: businessScriptNames) }
    public static var loginOnlyBundle: String { combinedBundle(names: loginPageScripts) }

    public static func enableSnapshotReplayJS(contextKey: String) -> String {
        let safe = contextKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        return "window.__XDL__ && window.__XDL__.setSnapshotReplay && window.__XDL__.setSnapshotReplay(true, '\(safe)');"
    }

    public static func disableSnapshotReplayJS() -> String {
        return "window.__XDL__ && window.__XDL__.setSnapshotReplay && window.__XDL__.setSnapshotReplay(false);"
    }

    public static let captureAnchorJS = "(window.__XDL__ && window.__XDL__.capturePositionAnchor) ? JSON.stringify(window.__XDL__.capturePositionAnchor()) : ''"

    public static func restoreAnchorJS(anchorTweetId: String, anchorOffsetY: Double, scrollTop: Double) -> String {
        let idEsc = anchorTweetId.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
        return """
        (function() {
          if (!(window.__XDL__ && window.__XDL__.restorePositionAnchor)) {
            window.scrollTo(0, \(max(0, scrollTop)));
            return false;
          }
          return window.__XDL__.restorePositionAnchor({
            anchorTweetId: "\(idEsc)",
            anchorOffsetY: \(anchorOffsetY),
            scrollTop: \(max(0, scrollTop))
          });
        })();
        """
    }

    public static func pauseWebVideosJS(active: Bool) -> String {
        if active {
            return "window.__xdlNativePlayerActive = true; window.__xdlPauseAllWebVideos && window.__xdlPauseAllWebVideos();"
        }
        return "window.__xdlNativePlayerActive = false;"
    }
}
