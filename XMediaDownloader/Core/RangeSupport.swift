import Foundation

public struct TransferPlan: Equatable {
    public enum Action: Equatable {
        case append
        case overwriteTruncate
    }
    public var action: Action
    public var writeOffset: Int64
    public var totalBytes: Int64 // -1 when unknown
    public var note: String

    public init(action: Action, writeOffset: Int64, totalBytes: Int64, note: String = "") {
        self.action = action
        self.writeOffset = writeOffset
        self.totalBytes = totalBytes
        self.note = note
    }
}

public enum RangePlanError: Error, Equatable {
    case rangeStartMismatch(serverStart: Int64, localBytes: Int64)
}

public enum RangeSupport {
    static func width(_ choice: Int, total: Int64) -> Int {
        guard total > 0 else { return 1 }
        if choice > 0, AppConstants.threadsPerDownloadOptions.contains(choice) { return choice }
        let mib: Int64 = 1024 * 1024
        if total < 2 * mib { return 1 }
        if total < 10 * mib { return 2 }
        return total < 50 * mib ? 4 : 8
    }

    /// Parse `Content-Range: bytes start-end/total` (total may be `*` -> nil).
    public static func parseContentRange(_ header: String?) -> (start: Int64, end: Int64, total: Int64?)? {
        guard let h = header else { return nil }
        let trimmed = h.trimmingCharacters(in: .whitespaces)
        let pattern = #"(?i)^bytes\s+(\d+)-(\d+)/(\d+|\*)$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              m.numberOfRanges >= 4 else { return nil }
        guard let sr = Range(m.range(at: 1), in: trimmed),
              let er = Range(m.range(at: 2), in: trimmed),
              let tr = Range(m.range(at: 3), in: trimmed),
              let start = Int64(trimmed[sr]),
              let end = Int64(trimmed[er]) else { return nil }
        let totalStr = String(trimmed[tr])
        let total = totalStr == "*" ? nil : Int64(totalStr)
        return (start, end, total)
    }

    /// Decide whether to append or truncate `.part` based on HTTP status and Range headers.
    public static func makePlan(
        statusCode: Int,
        localBytes: Int64,
        contentLength: String?,
        contentRange: String?
    ) throws -> TransferPlan {
        if statusCode == 206 {
            guard let cr = parseContentRange(contentRange) else {
                throw RangePlanError.rangeStartMismatch(serverStart: -1, localBytes: localBytes)
            }
            guard cr.start == localBytes else {
                throw RangePlanError.rangeStartMismatch(serverStart: cr.start, localBytes: localBytes)
            }
            let total: Int64
            if let t = cr.total, t > 0 {
                total = t // denominator of Content-Range, NEVER Content-Length!
            } else {
                total = cr.end + 1
            }
            return TransferPlan(action: .append, writeOffset: localBytes, totalBytes: total, note: "206 断点续传")
        }
        if statusCode == 200 {
            let total = (contentLength.flatMap { Int64($0) }) ?? -1
            if localBytes > 0 {
                return TransferPlan(action: .overwriteTruncate, writeOffset: 0, totalBytes: total, note: "200 忽略 Range，清空重下")
            }
            return TransferPlan(action: .overwriteTruncate, writeOffset: 0, totalBytes: total, note: "200 全新下载")
        }
        return TransferPlan(action: .overwriteTruncate, writeOffset: 0, totalBytes: -1, note: "HTTP \(statusCode)")
    }

    /// Sanitize storage image URL fallback chain: orig -> 4096x4096 -> large (strip old name suffix).
    /// Same rule as shared 20-tweet-dom.js pbsUrls: returns (id, urlOrig, urlLarge, urlPreview).
    public static func pbsUrls(_ src: String) -> (id: String, baseUrl: String, urlOrig: String, urlLarge: String, previewUrl: String) {
        var noQuery = src.components(separatedBy: "?").first ?? src
        noQuery = noQuery.replacingOccurrences(of: ":(small|medium|large|orig|4096x4096)$", with: "", options: .regularExpression)
        var ext = "jpg"
        if let fmtRange = src.range(of: #"[?&]format=([A-Za-z]+)"#, options: .regularExpression) {
            let seg = String(src[fmtRange])
            if let eq = seg.firstIndex(of: "=") {
                let fmtVal = String(seg[seg.index(after: eq)...]).lowercased()
                if ["jpg", "jpeg", "png", "webp"].contains(fmtVal) { ext = fmtVal }
            }
        }
        var stem = noQuery
        if let re = try? NSRegularExpression(pattern: #"\.(jpg|jpeg|png|webp)$"#, options: [.caseInsensitive]),
           let m = re.firstMatch(in: noQuery, range: NSRange(noQuery.startIndex..., in: noQuery)),
           let rFull = Range(m.range(at: 0), in: noQuery),
           let rExt = Range(m.range(at: 1), in: noQuery) {
            let rawExt = String(noQuery[rExt]).lowercased()
            if src.range(of: #"[?&]format="#, options: .regularExpression) == nil { ext = rawExt == "jpeg" ? "jpg" : rawExt }
            stem = String(noQuery[rFull.lowerBound ..< rFull.upperBound]).isEmpty ? noQuery : String(noQuery[..<rFull.lowerBound])
        }
        let id = stem.components(separatedBy: "/").last ?? ""
        let base = "https://pbs.twimg.com/media/\(id)"
        return (
            id: id,
            baseUrl: noQuery,
            urlOrig: "\(base)?format=\(ext)&name=orig",
            urlLarge: "\(base)?format=\(ext)&name=large",
            previewUrl: "\(base)?format=\(ext)&name=small"
        )
    }

    public static func pbsOriginalURL(from raw: String) -> String {
        return pbsUrls(raw).urlOrig
    }

    public static func imageFallbackLadder(from url: String) -> [String] {
        let u = pbsUrls(url)
        guard u.baseUrl.contains("pbs.twimg.com/media/") else { return [url] }
        let baseNoExt = u.urlOrig.components(separatedBy: "?")[0]
        let ext = u.urlOrig.components(separatedBy: "format=").last?.components(separatedBy: "&").first ?? "jpg"
        return [
            "\(baseNoExt)?format=\(ext)&name=orig",
            "\(baseNoExt)?format=\(ext)&name=4096x4096",
            "\(baseNoExt)?format=\(ext)&name=large"
        ]
    }
}
