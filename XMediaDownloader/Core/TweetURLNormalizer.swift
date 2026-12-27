import Foundation

public enum TweetURLNormalizer {
    private static let allowedHosts: Set<String> = [
        "x.com", "www.x.com", "mobile.x.com",
        "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com",
        "vxtwitter.com", "fxtwitter.com", "fixupx.com", "fixvx.com"
    ]

    /// Pure synchronous normalization (t.co must be resolved first via resolveShortLinkIfNeeded).
    public static func normalize(_ raw: String) throws -> (url: String, tweetId: String, user: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty {
            throw ParseError(code: "invalid_url", message: "推文链接不能为空")
        }
        if !s.contains("://") { s = "https://" + s }
        guard let comps = URLComponents(string: s), let host = comps.host?.lowercased() else {
            throw ParseError(code: "invalid_url", message: "推文链接格式无效")
        }
        if host == "t.co" {
            throw ParseError(code: "invalid_url", message: "t.co 短链需先展开后再规范化")
        }
        guard allowedHosts.contains(host) else {
            throw ParseError(code: "invalid_url", message: "不支持的链接域名: \(host)")
        }
        let path = comps.path
        let pattern = #"^/(?:i/web/|([A-Za-z0-9_]{1,30})/)?(?:status|statuses)/(\d{1,25})(?:/|$)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
              m.numberOfRanges >= 3,
              let idRange = Range(m.range(at: 2), in: path) else {
            throw ParseError(code: "invalid_url", message: "无法从链接中识别推文 ID")
        }
        let tweetId = String(path[idRange])
        var user = "i"
        if m.range(at: 1).location != NSNotFound, let ur = Range(m.range(at: 1), in: path) {
            user = String(path[ur])
        }
        let canonical = "https://x.com/\(user)/status/\(tweetId)"
        return (canonical, tweetId, user)
    }

    public static func isAllowedShortLink(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        return URLComponents(string: s)?.host?.lowercased() == "t.co"
    }

    public static func isTrustedXHost(_ host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        return h == "x.com" || h.hasSuffix(".x.com") || h == "twitter.com" || h.hasSuffix(".twitter.com")
    }
}
