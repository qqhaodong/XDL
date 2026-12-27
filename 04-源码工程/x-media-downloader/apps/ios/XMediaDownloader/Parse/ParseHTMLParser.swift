import Foundation

/// Pure HTML parser for the upstream 3-step result page (1:1 port of verified client.py rules).
/// Zero network dependencies so XCTest can verify against HTML fixtures deterministically.
public enum ParseHTMLParser {
    private static func firstCapture(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func decodeEntities(_ s: String) -> String {
        return s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func extractTagAttr(_ attr: String, tag: String, valuePattern: String) -> String? {
        return firstCapture(#"\b"# + attr + #"\s*=\s*"# + valuePattern, in: tag)
    }

    public static func extractTokens(fromHomeHTML html: String) -> (csrf: String, gql: String)? {
        let csrf = firstCapture(#"name="csrfmiddlewaretoken"\s+value="([^"]+)""#, in: html, options: [])
        let gql = firstCapture(#"name="gql"\s+value="([^"]+)""#, in: html, options: [])
        guard let c = csrf, let g = gql, !c.isEmpty, !g.isEmpty else { return nil }
        return (c, g)
    }

    private static func buildVariant(url: String, rawLabel: String, mediaIndex: Int) -> VideoVariant {
        let label = rawLabel.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        if let m = try? NSRegularExpression(pattern: #"^\s*(\d+)\s*[x×]\s*(\d+)\s*:\s*([A-Za-z0-9]+)\s*$"#),
           let match = m.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           match.numberOfRanges >= 4,
           let rw = Range(match.range(at: 1), in: trimmed),
           let rh = Range(match.range(at: 2), in: trimmed),
           let rf = Range(match.range(at: 3), in: trimmed),
           let w = Int(trimmed[rw]), let h = Int(trimmed[rh]) {
            let fmt = String(trimmed[rf]).lowercased()
            let quality = "\(w)x\(h)"
            return VideoVariant(mediaIndex: mediaIndex, label: label, quality: quality, width: w, height: h, format: fmt, url: url, isBest: false)
        }
        return VideoVariant(mediaIndex: mediaIndex, label: label, quality: trimmed, width: nil, height: nil, format: "mp4", url: url, isBest: false)
    }

    /// Parse upstream result page HTML into per-video VideoGroup list (mediaIndex 1..N, thumbnail per group).
    public static func parseGroups(fromResultHTML html: String) throws -> [VideoGroup] {
        var section = html
        if let pos = html.range(of: #"id="download-section""#, options: .regularExpression) {
            section = String(html[pos.lowerBound...])
        }

        let cardMarker = "<div class=\"card-header\">"
        var chunks = section.components(separatedBy: cardMarker)
        if chunks.count > 1 {
            chunks.removeFirst()
        } else {
            chunks = [section]
        }

        var groups: [VideoGroup] = []
        for chunk in chunks {
            // Match <a ...> tags then read href & data-filename regardless of attribute order
            guard let tagRe = try? NSRegularExpression(pattern: #"<a\b[^>]*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { continue }
            let matches = tagRe.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk))
            var variants: [VideoVariant] = []
            var seenUrls = Set<String>()
            for m in matches {
                guard let r = Range(m.range, in: chunk) else { continue }
                let tag = String(chunk[r])
                guard let hrefRaw = extractTagAttr("href", tag: tag, valuePattern: #"("https://video\.twimg\.com[^"]*")"#) else { continue }
                let href = decodeEntities(String(hrefRaw.dropFirst().dropLast()))
                guard let labelRaw = extractTagAttr("data-filename", tag: tag, valuePattern: #"("[^"]*")"#) else { continue }
                let label = decodeEntities(String(labelRaw.dropFirst().dropLast()))
                if seenUrls.contains(href) { continue }
                seenUrls.insert(href)
                let v = buildVariant(url: href, rawLabel: label, mediaIndex: groups.count + 1)
                variants.append(v)
            }

            guard !variants.isEmpty else { continue }

            // Sort variants best-first inside this group, flag isBest on best URL
            let sorted = variants.sorted { a, b in
                if VideoVariant.higherScore(a, b) { return true }
                if VideoVariant.higherScore(b, a) { return false }
                return a.url < b.url
            }
            guard let best = sorted.first else { continue }
            let flagged = sorted.map { v in
                var copy = v
                copy.isBest = (v.url == best.url)
                return copy
            }
            var thumb: String? = nil
            if let t = firstCapture(#"<img\s+src="(https://pbs\.twimg\.com/[^"]+)""#, in: chunk) {
                thumb = decodeEntities(t)
            } else if let imgTagsRe = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]),
                      let im = imgTagsRe.firstMatch(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)),
                      let r = Range(im.range, in: chunk) {
                let tag = String(chunk[r])
                if let src = extractTagAttr("src", tag: tag, valuePattern: #"("https://pbs\.twimg\.com/[^"]*")"#) {
                    thumb = decodeEntities(String(src.dropFirst().dropLast()))
                }
            }

            groups.append(VideoGroup(mediaIndex: groups.count + 1, thumbnail: thumb, variants: flagged))
        }

        if groups.isEmpty {
            throw ParseError(
                code: "no_video",
                message: "解析结果页未找到视频直链：该推文可能不含视频/动图、已删除或上游页面结构已调整"
            )
        }
        return groups
    }

    /// Quality selection helper mirroring client.py pick_variant (throws quality_not_found when strict).
    public static func pickVariant(variants: [VideoVariant], quality: String?) throws -> VideoVariant {
        guard let first = variants.first else {
            throw ParseError(code: "no_video", message: "该推文没有可下载的视频")
        }
        _ = first
        let q = (quality ?? "best").trimmingCharacters(in: .whitespaces).lowercased()
        let sortedDesc = variants.sorted { VideoVariant.higherScore($0, $1) }
        if ["best", "highest", "max", "source"].contains(q) { return sortedDesc[0] }
        if ["worst", "lowest", "min"].contains(q) { return sortedDesc[sortedDesc.count - 1] }
        for v in variants where q == v.label.lowercased() || q == v.quality.lowercased() {
            return v
        }
        if q.range(of: #"^\d{3,4}p?$"#, options: .regularExpression) != nil,
           let target = Int(q.replacingOccurrences(of: "p", with: "")) {
            let exact = variants.filter { $0.height == target || $0.width == target }
            if let top = exact.sorted(by: { VideoVariant.higherScore($0, $1) }).first { return top }
            let notTaller = variants.filter { ($0.height ?? 0) <= target }
            if let top = notTaller.sorted(by: { VideoVariant.higherScore($0, $1) }).first { return top }
            return sortedDesc[sortedDesc.count - 1]
        }
        let avail = variants.map { $0.quality }.joined(separator: "、")
        throw ParseError(code: "quality_not_found", message: "不支持的清晰度 '\(quality ?? "")'，可用清晰度: \(avail)")
    }
}
