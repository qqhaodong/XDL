import Foundation
import WebKit
import Combine

public enum LoginTarget: Equatable {
    case homeTimeline
    case explore
    case notifications
    case restoreURL(String)

    public var urlString: String {
        switch self {
        case .homeTimeline: return AppConstants.homeRoot
        case .explore: return AppConstants.exploreRoot
        case .notifications: return AppConstants.notificationsUrl
        case .restoreURL(let u): return u
        }
    }
}

@MainActor
public final class SessionManager: ObservableObject {
    public static let shared = SessionManager()

    @Published public private(set) var isLoggedIn: Bool = false
    @Published public private(set) var currentUserId: String?
    @Published public private(set) var screenName: String?

    public var onSessionCleared: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let uidKey = "xdl_session_user_id"
    private let handleKey = "xdl_session_screen_name"
    private let cookieStore: WKHTTPCookieStore

    private init() {
        self.cookieStore = WKWebsiteDataStore.default().httpCookieStore
        self.currentUserId = defaults.string(forKey: uidKey)
        self.screenName = defaults.string(forKey: handleKey)
    }

    public func cookies() async -> [HTTPCookie] {
        return await cookieStore.allCookies()
    }

    /// Restore backed-up cookies into WKHTTPCookieStore before initial WebView loads (cold-start auto login).
    public func restoreCookiesFromVaultIfNeeded() async {
        let backed = CookieVault.shared.loadCookies()
        guard !backed.isEmpty else {
            await refreshFromWebKitCookies()
            return
        }
        for c in backed {
            await cookieStore.setCookie(c)
        }
        await refreshFromWebKitCookies()
        DiagnosticsKit.shared.log("session", "已从 Keychain 回填 \(backed.count) 条 Cookie")
    }

    public func refreshFromWebKitCookies() async {
        let all = await cookieStore.allCookies()
        updateAuthState(from: all)
        if isLoggedIn {
            CookieVault.shared.saveCookies(all)
        }
    }

    public func updateAuthState(from cookies: [HTTPCookie]) {
        let relevant = cookies.filter { c in
            let d = c.domain.lowercased()
            return d.contains("x.com") || d.contains("twitter.com")
        }
        let auth = relevant.first { $0.name == "auth_token" && !$0.value.isEmpty && $0.value.count >= 10 }
        let newLoggedIn = auth != nil
        if newLoggedIn != isLoggedIn {
            isLoggedIn = newLoggedIn
            DiagnosticsKit.shared.log("session", "登录态变更: \(isLoggedIn ? "已登录" : "未登录")")
        }

        var uid: String?
        if let twid = relevant.first(where: { $0.name == "twid" }) {
            let decoded = twid.value.removingPercentEncoding ?? twid.value
            if let r = decoded.range(of: #"u=(\d{1,25})"#, options: .regularExpression) {
                let token = String(decoded[r]).replacingOccurrences(of: "u=", with: "")
                uid = token
            }
        }
        if isLoggedIn {
            if let uid, !uid.isEmpty, uid != currentUserId {
                currentUserId = uid
                defaults.set(uid, forKey: uidKey)
            }
        } else if !isLoggedIn {
            currentUserId = nil
            defaults.removeObject(forKey: uidKey)
            screenName = nil
            defaults.removeObject(forKey: handleKey)
        }
    }

    public func noteAccountHandle(fromUrl urlString: String) {
        guard let comps = URLComponents(string: urlString) else { return }
        let parts = comps.path.components(separatedBy: "/").filter { !$0.isEmpty }
        guard let first = parts.first,
              !["home", "explore", "notifications", "i", "search", "settings", "messages", "login", "signup"].contains(first),
              first.range(of: #"^[A-Za-z0-9_]{1,30}$"#, options: .regularExpression) != nil else { return }
        let handle = "@" + first
        if handle != screenName {
            screenName = handle
            defaults.set(handle, forKey: handleKey)
        }
    }

    public func extractUserIdFromCookies(_ cookies: [HTTPCookie]) -> String? {
        if let twid = cookies.first(where: { $0.name == "twid" }) {
            let decoded = twid.value.removingPercentEncoding ?? twid.value
            if let r = decoded.range(of: #"u=(\d{1,25})"#, options: .regularExpression) {
                return String(decoded[r]).replacingOccurrences(of: "u=", with: "")
            }
        }
        return nil
    }

    /// D7 / M-04 atomic logout cleanup: wipe X cookies + Keychain + snapshots + web session state.
    /// Preserves downloaded files and DownloadTask DB records.
    public func performLogoutCleanup() async {
        // 1. Clear WebKit cookies for X domains
        let all = await cookieStore.allCookies()
        for c in all {
            let d = c.domain.lowercased()
            if d.contains("x.com") || d.contains("twitter.com") {
                await cookieStore.deleteCookie(c)
            }
        }
        // 2. Clear Keychain vault
        CookieVault.shared.clear()
        // 3. Physically delete snapshots + session state index
        SnapshotStore.shared.clearAllSnapshots()
        DownloadStoreSharedSessionCleaner.clearSessionState()
        // 4. Reset memory state
        isLoggedIn = false
        currentUserId = nil
        screenName = nil
        defaults.removeObject(forKey: uidKey)
        defaults.removeObject(forKey: handleKey)
        onSessionCleared?()
        DiagnosticsKit.shared.log("session", "已退出登录并清理 Cookie 与快照（保留已下载文件）")
    }
}

/// Small helper for web_session_state cleanup without exposing internals.
public enum DownloadStoreSharedSessionCleaner {
    public static func clearSessionState() {
        try? SQLiteSessionCleaner.db.run("DELETE FROM web_session_state")
    }

    private enum SQLiteSessionCleaner {
        static let db = SessionDBBridge.db
    }

    private enum SessionDBBridge {
        static let db: SQLiteDatabase = DownloadDB.shared.db
    }
}
