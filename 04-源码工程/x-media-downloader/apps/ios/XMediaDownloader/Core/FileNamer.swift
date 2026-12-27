import Foundation

public enum FileNamer {
    public static func batchTimeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f.string(from: date)
    }

    /// O5 file name: generated once at enqueue time, never renamed on pause/resume/retry.
    public static func makeFileName(item: UnifiedMediaItem, batchItems: [UnifiedMediaItem], createdAt: Date, actualExt: String? = nil) -> String {
        let t = batchTimeString(createdAt)
        let videos = batchItems.filter { $0.kind == .video || $0.kind == .gif }
        let images = batchItems.filter { $0.kind == .image }
        let isVideo = item.kind.isVideoLike
        let tweetId = sanitizeId(item.tweetId)

        var core: String
        var ext: String
        if isVideo {
            let q = sanitizeToken(item.quality.replacingOccurrences(of: "×", with: "x"))
            if videos.count <= 1 {
                core = "twitter_\(tweetId)_\(q)_\(t)"
            } else {
                let vi = item.videoIndex ?? 1
                core = "twitter_\(tweetId)_v\(vi)_\(q)_\(t)"
            }
            ext = "mp4"
        } else {
            let rawExt = (actualExt ?? item.format).lowercased()
            ext = ["jpg", "jpeg", "png", "webp"].contains(rawExt) ? (rawExt == "jpeg" ? "jpg" : rawExt) : "jpg"
            let ii = item.imageIndex ?? 1
            if images.count <= 1 && videos.isEmpty {
                // Pure single-image batch omits img index
                core = "twitter_\(tweetId)_orig_\(t)"
            } else {
                // Multiple images OR mixed image+video batch always include img<index>
                core = "twitter_\(tweetId)_img\(ii)_orig_\(t)"
            }
        }
        var name = sanitizeToken(core) + ".\(ext)"
        if name.utf8.count > 200 {
            name = String(name.prefix(190)) + "." + ext
        }
        return name
    }

    public static func sanitizeToken(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-x."))
        let filtered = s.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        return filtered.isEmpty ? "media" : filtered
    }

    public static func sanitizeId(_ s: String) -> String {
        let digits = s.filter { $0.isNumber }
        return digits.isEmpty ? "0" : String(digits.prefix(25))
    }

    public static func uniquified(_ name: String, exists: (String) -> Bool) -> String {
        if !exists(name) { return name }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var i = 1
        while i < 10000 {
            let candidate = ext.isEmpty ? "\(stem)_\(i)" : "\(stem)_\(i).\(ext)"
            if !exists(candidate) { return candidate }
            i += 1
        }
        return name
    }
}
