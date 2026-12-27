import Foundation

public struct ParseSelfCheckResult {
    public let ok: Bool
    public let latencyMs: Int
    public let engineLine: String
    public let message: String
}

public struct ParseEngineStats {
    public var totalRequests: Int = 0
    public var cacheHits: Int = 0
    public var failures: Int = 0
    public var lastUpstreamLatencyMs: Int = 0
}

/// In-process native ParseEngine running INSIDE the App (no standalone backend server).
///
/// 3-step flow over HTTPS directly from App to https://twittervideodownloader.com:
///  1) GET /en/ -> session cookies (csrftoken) + hidden csrfmiddlewaretoken & gql
///  2) POST /download (form: csrfmiddlewaretoken, tweet, gql; Cookie includes cloudflares=<epochSec>)
///  3) Parse result HTML groups -> VideoGroup (best per media_index + per-group thumbnail + variants)
///
/// X cookies are NEVER sent here (manual isolated cookie jar; ephemeral session with cookie storage disabled).
public actor ParseEngine {
    public static let shared = ParseEngine()

    private struct CacheEntry {
        let bundle: ParseBundle
        let cachedAt: Date
    }

    private let session: URLSession
    private let cacheTTL: TimeInterval = TimeInterval(AppConstants.parseCacheTtlSec)
    private let sessionTTL: TimeInterval = TimeInterval(AppConstants.upstreamSessionTtlSec)
    private let minInterval: TimeInterval = Double(AppConstants.parseMinIntervalMs) / 1000.0

    private var cookieJar: [String: String] = [:]
    private var csrfToken: String?
    private var gqlToken: String?
    private var sessionFetchedAt: Date = .distantPast
    private var lastUpstreamStart: Date = .distantPast
    private var lastUpstreamDuration: TimeInterval = 0

    private var cache: [String: CacheEntry] = [:]
    private var inflight: [String: Task<ParseBundle, Error>] = [:]

    private var stats = ParseEngineStats()
    private let baseURL = AppConstants.upstreamParseBaseUrl

    private init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = TimeInterval(AppConstants.parseTimeoutSec)
        cfg.timeoutIntervalForResource = TimeInterval(AppConstants.parseTimeoutSec)
        cfg.urlCache = nil
        self.session = URLSession(configuration: cfg)
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func getStats() -> ParseEngineStats {
        return stats
    }

    private func throttleUpstream() async {
        let now = Date()
        let gap = now.timeIntervalSince(lastUpstreamStart)
        if gap < minInterval {
            let ns = UInt64((minInterval - gap) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
        }
        lastUpstreamStart = Date()
    }

    private func applyCookiesAndHeaders(to req: inout URLRequest, extraCookie: String? = nil, includeUpstreamHeaders: Bool) {
        req.setValue(AppConstants.parseUpstreamUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        // Explicitly clear Referer by default; only set same-origin Referer on /download POST when required.
        req.setValue(nil, forHTTPHeaderField: "Referer")
        var pairs = cookieJar.map { "\($0.key)=\($0.value)" }
        if let extra = extraCookie { pairs.append(extra) }
        if !pairs.isEmpty {
            req.setValue(pairs.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        if includeUpstreamHeaders {
            req.setValue("en", forHTTPHeaderField: "Accept-Language")
        }
    }

    private func absorbCookies(from response: HTTPURLResponse) {
        for (k, v) in response.allHeaderFields {
            guard let key = k as? String, key.lowercased() == "set-cookie" else { continue }
            let rawValues: [String]
            if let s = v as? String { rawValues = [s] }
            else if let arr = v as? [String] { rawValues = arr }
            else { continue }
            for raw in rawValues {
                let first = raw.components(separatedBy: ";").first ?? raw
                if let eq = first.firstIndex(of: "=") {
                    let name = String(first[..<eq]).trimmingCharacters(in: .whitespaces)
                    let value = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { cookieJar[name] = value }
                }
            }
        }
    }

    private func fetchSession(forceRefresh: Bool = false) async throws {
        let expired = Date().timeIntervalSince(sessionFetchedAt) > sessionTTL
        if !forceRefresh, csrfToken != nil, gqlToken != nil, !expired { return }

        guard let url = URL(string: baseURL + AppConstants.upstreamHomePath) else {
            throw ParseError(code: "upstream_error", message: "上游首页地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: TimeInterval(AppConstants.parseTimeoutSec))
        req.httpMethod = "GET"
        applyCookiesAndHeaders(to: &req, includeUpstreamHeaders: true)

        await throttleUpstream()
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw ParseError(code: "upstream_error", message: "上游首页响应类型异常")
            }
            absorbCookies(from: http)
            guard http.statusCode == 200 else {
                throw ParseError(code: "upstream_error", message: "访问上游首页返回 HTTP \(http.statusCode)", httpStatus: http.statusCode)
            }
            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard let tokens = ParseHTMLParser.extractTokens(fromHomeHTML: html) else {
                throw ParseError(code: "upstream_error", message: "未能从上游首页提取 csrf/gql 令牌（上游页面结构可能已变更）")
            }
            csrfToken = tokens.csrf
            gqlToken = tokens.gql
            sessionFetchedAt = Date()
        } catch let pe as ParseError {
            throw pe
        } catch {
            throw ParseError(code: "upstream_error", message: "访问上游首页失败: \(error.localizedDescription)")
        }
    }

    private func postDownloadHTML(tweetUrl: String) async throws -> String {
        var lastError: Error?

        for attempt in 0..<2 {
            try await fetchSession(forceRefresh: attempt > 0)
            guard let csrf = csrfToken, let gql = gqlToken,
                  let url = URL(string: baseURL + AppConstants.upstreamDownloadPath) else {
                throw ParseError(code: "upstream_error", message: "上游令牌未就绪")
            }

            let ts = String(Int(Date().timeIntervalSince1970))
            var req = URLRequest(url: url, timeoutInterval: TimeInterval(AppConstants.parseTimeoutSec))
            req.httpMethod = "POST"
            applyCookiesAndHeaders(to: &req, extraCookie: "cloudflares=\(ts)", includeUpstreamHeaders: false)
            // Same-origin CSRF headers required by Django on https://twittervideodownloader.com ONLY.
            req.setValue(baseURL + AppConstants.upstreamHomePath, forHTTPHeaderField: "Referer")
            req.setValue(baseURL, forHTTPHeaderField: "Origin")
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue("*/*", forHTTPHeaderField: "Accept")
            req.httpBody = formEncode([
                "csrfmiddlewaretoken": csrf,
                "tweet": tweetUrl,
                "gql": gql
            ])

            let start = Date()
            await throttleUpstream()
            do {
                let (data, resp) = try await session.data(for: req)
                stats.totalRequests += 1
                stats.lastUpstreamLatencyMs = Int(Date().timeIntervalSince(start) * 1000)
                guard let http = resp as? HTTPURLResponse else {
                    throw ParseError(code: "upstream_error", message: "上游解析响应异常")
                }
                absorbCookies(from: http)

                let retryableCodes: Set<Int> = [403, 419, 429, 500, 502, 503, 504]
                if retryableCodes.contains(http.statusCode) && attempt == 0 {
                    lastError = ParseError(code: "upstream_error", message: "上游暂时返回 HTTP \(http.statusCode)，换会话重试")
                    continue
                }
                guard http.statusCode == 200 else {
                    throw ParseError(code: "upstream_error", message: "上游解析返回 HTTP \(http.statusCode)", httpStatus: http.statusCode)
                }

                if let finalURL = http.url {
                    let p = (finalURL.path as NSString).standardizingPath
                    if p == "/error" || p.hasSuffix("/error") || finalURL.path.contains("/error") {
                        throw ParseError(code: "no_video", message: "该推文不存在、不含视频/动图，或上游暂时无法获取该推文")
                    }
                }
                let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                return html
            } catch let pe as ParseError {
                throw pe
            } catch {
                lastError = error
                continue
            }
        }
        stats.failures += 1
        if let pe = lastError as? ParseError { throw pe }
        throw ParseError(code: "upstream_error", message: "请求上游解析失败: \(lastError?.localizedDescription ?? "网络异常")")
    }

    private func formEncode(_ fields: [String: String]) -> Data {
        let encoded = fields.map { (k, v) -> String in
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._*"))
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.sorted().joined(separator: "&")
        return Data(encoded.utf8)
    }

    private func resolveShortLinkIfNeeded(_ raw: String) async throws -> String {
        guard TweetURLNormalizer.isAllowedShortLink(raw) else { return raw }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s) else {
            throw ParseError(code: "invalid_url", message: "短链地址无效")
        }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue(AppConstants.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(nil, forHTTPHeaderField: "Referer")
        do {
            let (_, resp) = try await session.data(for: req)
            if let final = resp.url?.absoluteString { return final }
        } catch {
            throw ParseError(code: "invalid_url", message: "无法展开 t.co 短链: \(error.localizedDescription)")
        }
        throw ParseError(code: "invalid_url", message: "无法展开 t.co 短链")
    }

    public func parse(tweetUrl: String, refresh: Bool = false) async throws -> ParseBundle {
        let tStart = Date()
        let expanded = try await resolveShortLinkIfNeeded(tweetUrl)
        let norm: (url: String, tweetId: String, user: String)
        do {
            norm = try TweetURLNormalizer.normalize(expanded)
        } catch let pe as ParseError {
            throw pe
        }

        let key = norm.url
        if !refresh, let hit = cache[key], Date().timeIntervalSince(hit.cachedAt) < cacheTTL {
            stats.cacheHits += 1
            var cachedBundle = hit.bundle
            cachedBundle.cached = true
            return cachedBundle
        }

        if let running = inflight[key] {
            return try await running.value
        }

        let task = Task<ParseBundle, Error> {
            if UserDefaults.standard.bool(forKey: "dev_simulate_upstream_failure") {
                throw ParseError(code: "upstream_error", message: "开发者设置已开启「模拟上游故障」（502）")
            }
            let html = try await self.postDownloadHTML(tweetUrl: key)
            let groups = try ParseHTMLParser.parseGroups(fromResultHTML: html)
            let ms = Int(Date().timeIntervalSince(tStart) * 1000)
            let bundle = ParseBundle(
                tweetId: norm.tweetId,
                tweetUrl: key,
                groups: groups,
                fetchedAt: Date(),
                cached: false,
                elapsedMs: ms
            )
            await self.storeInCache(bundle, key: key)
            return bundle
        }

        inflight[key] = task
        defer { inflight[key] = nil }
        do {
            return try await task.value
        } catch {
            stats.failures += 1
            throw error
        }
    }

    private func storeInCache(_ bundle: ParseBundle, key: String) {
        cache[key] = CacheEntry(bundle: bundle, cachedAt: Date())
        if cache.count > 500 {
            let now = Date()
            cache = cache.filter { now.timeIntervalSince($0.value.cachedAt) < cacheTTL }
        }
    }

    /// Refresh direct link for exact media_index and preferred quality (used on HTTP 403 / 直链过期).
    public func refreshedURL(tweetUrl: String, mediaIndex: Int, quality: String) async throws -> String {
        let bundle = try await parse(tweetUrl: tweetUrl, refresh: true)
        guard let group = bundle.group(forMediaIndex: mediaIndex) else {
            throw ParseError(code: "media_not_found", message: "刷新后未找到第 \(mediaIndex) 个视频分组")
        }
        if let exact = group.variants.first(where: { $0.quality == quality }) {
            return exact.url
        }
        guard let chosen = group.variant(forQuality: quality) else {
            throw ParseError(code: "quality_not_found", message: "刷新后该分组无可用清晰度")
        }
        return chosen.url
    }

    /// Settings item 11 self-check: verifies local engine and upstream reachability + token fetch (real network).
    public func selfCheck() async -> ParseSelfCheckResult {
        let t0 = Date()
        do {
            try await fetchSession(forceRefresh: true)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return ParseSelfCheckResult(
                ok: true,
                latencyMs: ms,
                engineLine: "内置解析引擎（App 进程内原生运行）",
                message: "引擎就绪 · 上游首页与令牌获取成功 · \(ms) ms"
            )
        } catch let pe as ParseError {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return ParseSelfCheckResult(
                ok: false,
                latencyMs: ms,
                engineLine: "内置解析引擎（App 进程内原生运行）",
                message: "自检失败：\(pe.message)（\(ms) ms）"
            )
        } catch {
            return ParseSelfCheckResult(ok: false, latencyMs: Int(Date().timeIntervalSince(t0) * 1000), engineLine: "内置解析引擎（App 进程内原生运行）", message: "自检失败：\(error.localizedDescription)")
        }
    }

    public func invalidateCache(tweetUrl: String) {
        let normalized = (try? TweetURLNormalizer.normalize(tweetUrl))?.url ?? tweetUrl
        cache.removeValue(forKey: normalized)
    }
}
