import Foundation
import Security

/// Keychain-backed encrypted cookie vault for X session cookies (solves session-cookie loss on force-quit).
public final class CookieVault {
    public static let shared = CookieVault()

    private let service = "com.personal.xdlbrowser.cookievault"
    private let account = "x_session_cookies_v1"
    private var lastSaveTime: Date = .distantPast
    private let lock = NSLock()

    private init() {}

    private func baseQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func saveCookies(_ cookies: [HTTPCookie], force: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if !force && Date().timeIntervalSince(lastSaveTime) * 1000 < Double(AppConstants.cookieBackupThrottleMs) {
            return
        }
        lastSaveTime = Date()

        let filtered = cookies.filter { c in
            let d = c.domain.lowercased()
            return d.contains("x.com") || d.contains("twitter.com")
        }
        let rows: [[String: Any]] = filtered.map { c in
            var row: [String: Any] = [
                "name": c.name,
                "value": c.value,
                "domain": c.domain,
                "path": c.path,
                "isSecure": c.isSecure
            ]
            if let exp = c.expiresDate {
                row["expires"] = exp.timeIntervalSince1970
            }
            return row
        }

        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: []) else { return }
        var query = baseQuery()
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            query.merge(attrs) { _, new in new }
            SecItemAdd(query as CFDictionary, nil)
        }
    }

    public func loadCookies() -> [HTTPCookie] {
        lock.lock()
        defer { lock.unlock() }
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var cookies: [HTTPCookie] = []
        for r in rows {
            guard let name = r["name"] as? String,
                  let value = r["value"] as? String,
                  let domain = r["domain"] as? String else { continue }
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: domain,
                .path: (r["path"] as? String) ?? "/",
                .secure: (r["isSecure"] as? Bool) ?? true ? "TRUE" : "FALSE"
            ]
            if let exp = r["expires"] as? TimeInterval {
                props[.expires] = Date(timeIntervalSince1970: exp)
            } else {
                // Session cookie -> extend locally so WebKit keeps it across launches; server still validates token.
                props[.expires] = Date().addingTimeInterval(180 * 86400)
            }
            if let c = HTTPCookie(properties: props) { cookies.append(c) }
        }
        return cookies
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        SecItemDelete(baseQuery() as CFDictionary)
    }
}
