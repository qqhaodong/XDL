import Foundation

public enum TabId: String, Codable, CaseIterable {
    case home, search, downloads, settings

    public var title: String {
        switch self {
        case .home: return "推文"
        case .search: return "搜索"
        case .downloads: return "下载"
        case .settings: return "设置"
        }
    }

    public var icon: String {
        switch self {
        case .home: return "house"
        case .search: return "magnifyingglass"
        case .downloads: return "arrow.down.to.line"
        case .settings: return "gearshape"
        }
    }
}

public enum MediaKind: String, Codable {
    case video, gif, image

    public var badgeTitle: String {
        switch self {
        case .video: return "视频"
        case .gif: return "动图"
        case .image: return "图片"
        }
    }

    public var isVideoLike: Bool { self == .video || self == .gif }
}

public enum SourceKind: String, Codable {
    case selfMedia = "self"
    case quoted

    public var isQuote: Bool { self == .quoted }
}

public enum TaskStatus: String, Codable {
    case queued, downloading, paused, waitingWifi, preparing, saving, pendingAuth, failed, completed
}

public enum PauseReason: String, Codable {
    case user, autoStartOff, wifi, network, system, systemRestart
}

// MARK: - Built-in ParseEngine output models

public struct VideoVariant: Codable, Equatable {
    public var mediaIndex: Int
    public var label: String
    public var quality: String
    public var width: Int?
    public var height: Int?
    public var format: String
    public var url: String
    public var isBest: Bool

    public init(mediaIndex: Int, label: String, quality: String, width: Int?, height: Int?, format: String, url: String, isBest: Bool) {
        self.mediaIndex = mediaIndex
        self.label = label
        self.quality = quality
        self.width = width
        self.height = height
        self.format = format
        self.url = url
        self.isBest = isBest
    }

    public var score: (Int, Int, Int) {
        let w = width ?? 0
        let h = height ?? 0
        return (w * h, h, w)
    }

    public static func higherScore(_ a: VideoVariant, _ b: VideoVariant) -> Bool {
        let sa = a.score
        let sb = b.score
        if sa.0 != sb.0 { return sa.0 > sb.0 }
        if sa.1 != sb.1 { return sa.1 > sb.1 }
        return sa.2 > sb.2
    }

    public var qualityDisplay: String {
        if let w = width, let h = height, w > 0, h > 0 {
            return "\(w)×\(h)"
        }
        return quality.isEmpty ? "MP4" : quality
    }
}

public struct VideoGroup: Codable, Equatable {
    public var mediaIndex: Int
    public var thumbnail: String?
    public var variants: [VideoVariant]

    public init(mediaIndex: Int, thumbnail: String?, variants: [VideoVariant]) {
        self.mediaIndex = mediaIndex
        self.thumbnail = thumbnail
        self.variants = variants
    }

    private static func highest(in list: [VideoVariant]) -> VideoVariant? {
        guard var bestItem = list.first else { return nil }
        for v in list.dropFirst() where VideoVariant.higherScore(v, bestItem) {
            bestItem = v
        }
        return bestItem
    }

    private static func lowest(in list: [VideoVariant]) -> VideoVariant? {
        guard var worstItem = list.first else { return nil }
        for v in list.dropFirst() where VideoVariant.higherScore(worstItem, v) {
            worstItem = v
        }
        return worstItem
    }

    /// Per-group highest quality (score: area, height, width). Never uses another group's best.
    public var best: VideoVariant? {
        return VideoGroup.highest(in: variants)
    }

    public var bestURL: String? { best?.url }

    public func bestMarkedFlag(_ v: VideoVariant) -> Bool {
        guard let b = best else { return false }
        return b.url == v.url
    }

    /// Pick a quality preference inside THIS group only (PRD §6.6 / §10.1 item 5).
    public func variant(forQuality pref: String) -> VideoVariant? {
        guard !variants.isEmpty else { return nil }
        let q = pref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty || q == "best" || q == "highest" || q == "max" || q == "source" {
            return best
        }
        if q == "worst" || q == "lowest" || q == "min" {
            return VideoGroup.lowest(in: variants)
        }
        for v in variants where q == v.label.lowercased() || q == v.quality.lowercased() {
            return v
        }
        if let num = Int(q.replacingOccurrences(of: "p", with: "")), q.range(of: #"^\d{3,4}p?$"#, options: .regularExpression) != nil {
            let exact = variants.filter { $0.height == num || $0.width == num }
            if let top = VideoGroup.highest(in: exact) { return top }
            let notTaller = variants.filter { ($0.height ?? 0) <= num }
            if let top = VideoGroup.highest(in: notTaller) { return top }
            return VideoGroup.lowest(in: variants)
        }
        return best
    }
}

public struct ParseBundle: Codable, Equatable {
    public var tweetId: String
    public var tweetUrl: String
    public var groups: [VideoGroup]
    public var fetchedAt: Date
    public var cached: Bool
    public var elapsedMs: Int

    public init(tweetId: String, tweetUrl: String, groups: [VideoGroup], fetchedAt: Date, cached: Bool, elapsedMs: Int) {
        self.tweetId = tweetId
        self.tweetUrl = tweetUrl
        self.groups = groups
        self.fetchedAt = fetchedAt
        self.cached = cached
        self.elapsedMs = elapsedMs
    }

    public var mediaCount: Int { groups.count }

    public func group(forMediaIndex index: Int) -> VideoGroup? {
        groups.first { $0.mediaIndex == index }
    }

    /// Refresh URL inside exact media_index and quality (fallback group best if preferred quality gone).
    public func refreshedURL(mediaIndex: Int, quality: String) -> String? {
        guard let g = group(forMediaIndex: mediaIndex) else { return nil }
        if let exact = g.variants.first(where: { $0.quality == quality }) {
            return exact.url
        }
        return g.variant(forQuality: quality)?.url ?? g.bestURL
    }
}

public struct ParseError: Error, LocalizedError, Equatable {
    public var code: String
    public var message: String
    public var httpStatus: Int?

    public init(code: String, message: String, httpStatus: Int? = nil) {
        self.code = code
        self.message = message
        self.httpStatus = httpStatus
    }

    public var errorDescription: String? { message }
}

// MARK: - Unified media model used by picker / player / viewer

public enum MediaItemBuildState: Equatable {
    case ready
    case failed(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

public struct UnifiedMediaItem: Identifiable, Equatable {
    public var id: String
    public var tweetId: String
    public var tweetUrl: String
    public var kind: MediaKind
    public var videoIndex: Int?
    public var imageIndex: Int?
    public var imageMediaKey: String?
    public var mediaOrder: Int
    public var quality: String
    public var qualityLabel: String
    public var format: String
    public var width: Int
    public var height: Int
    public var remoteUrl: String
    public var thumbRemoteUrl: String?
    public var previewUrl: String?
    public var urlLarge: String?
    public var sourceKind: SourceKind
    public var originTab: String
    public var durationSec: Double?
    public var buildState: MediaItemBuildState
    public var inActiveQueue: Bool
    public var downloadedBefore: Bool
    public var defaultChecked: Bool

    public var dedupeKey: String {
        UnifiedMediaItem.makeDedupeKey(
            tweetId: tweetId, kind: kind, videoIndex: videoIndex,
            imageMediaKey: imageMediaKey, quality: quality
        )
    }

    public static func makeDedupeKey(tweetId: String, kind: MediaKind, videoIndex: Int?, imageMediaKey: String?, quality: String) -> String {
        let mid = videoIndex.map { "v\($0)" } ?? "img_\(imageMediaKey ?? "")"
        return "\(tweetId)|\(kind.rawValue)|\(mid)|\(quality)"
    }

    public var isSelectable: Bool {
        if case .ready = buildState, !inActiveQueue { return true }
        return false
    }

    public var canOpenPlayer: Bool {
        return kind.isVideoLike && mediaOrder >= 0
    }
}

/// Raw item serialized by 20-tweet-dom.js / 30-media-hook.js.
public struct DomMediaItem: Codable {
    public var type: String
    public var imageMediaKey: String?
    public var baseUrl: String?
    public var urlOrig: String?
    public var urlLarge: String?
    public var previewUrl: String?
    public var posterUrl: String?
    public var domWidth: Int?
    public var domHeight: Int?
    public var width: Int?
    public var height: Int?
    public var kindGuess: String?
    public var mediaOrder: Int?
    public var videoIndex: Int?
    public var imageIndex: Int?
    public var sourceKind: String?
}

public struct ImageSequenceItem: Identifiable, Equatable {
    public var id: String { urlOrig }
    public var urlOrig: String
    public var urlLarge: String
    public var previewUrl: String
    public var imageMediaKey: String
    public var imageIndex: Int
    public var mediaOrder: Int
    public var localFilePath: String?
    public var sourceTask: DownloadTask?

    public init(urlOrig: String, urlLarge: String, previewUrl: String, imageMediaKey: String, imageIndex: Int, mediaOrder: Int, localFilePath: String? = nil, sourceTask: DownloadTask? = nil) {
        self.urlOrig = urlOrig
        self.urlLarge = urlLarge
        self.previewUrl = previewUrl
        self.imageMediaKey = imageMediaKey
        self.imageIndex = imageIndex
        self.mediaOrder = mediaOrder
        self.localFilePath = localFilePath
        self.sourceTask = sourceTask
    }
}

// MARK: - DownloadTask (34 columns aligned with shared/specs/db-schema-v1.sql)

public struct DownloadTask: Codable, Identifiable, Equatable {
    public var id: String
    public var dedupeKey: String
    public var tweetId: String
    public var tweetUrl: String
    public var kind: MediaKind
    public var videoIndex: Int?
    public var imageMediaKey: String?
    public var mediaOrder: Int
    public var fileName: String
    public var quality: String
    public var qualityLabel: String
    public var format: String
    public var width: Int?
    public var height: Int?
    public var remoteUrl: String
    public var sourceKind: SourceKind
    public var originTab: String
    public var thumbLocalPath: String?
    public var thumbRemoteUrl: String?
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var status: TaskStatus
    public var pauseReason: PauseReason?
    public var pendingSave: Bool
    public var errorCode: String?
    public var errorMessage: String?
    public var createdAt: Int64
    public var completedAt: Int64?
    public var destType: String?
    public var destRef: String?
    public var fileSizeSaved: Int64?
    public var lastPlayPositionMs: Int64
    public var batchId: String
    public var originUserId: String

    public var isCompleted: Bool { status == .completed }

    /// Preserve the original media identity and quality, without reusing the saved asset or task ID.
    func redownloadItem(originTab: String) -> UnifiedMediaItem {
        UnifiedMediaItem(
            id: UUID().uuidString, tweetId: tweetId, tweetUrl: tweetUrl, kind: kind,
            videoIndex: videoIndex, imageIndex: kind == .image ? 1 : nil, imageMediaKey: imageMediaKey,
            mediaOrder: mediaOrder, quality: quality, qualityLabel: qualityLabel, format: format,
            width: width ?? 0, height: height ?? 0, remoteUrl: remoteUrl,
            thumbRemoteUrl: thumbRemoteUrl, previewUrl: thumbRemoteUrl, urlLarge: nil,
            sourceKind: sourceKind, originTab: originTab, durationSec: nil,
            buildState: .ready, inActiveQueue: false, downloadedBefore: isCompleted, defaultChecked: true
        )
    }

    public var isActiveInQueue: Bool { AppConstants.activeStatuses.contains(status.rawValue) }

    public var canPause: Bool {
        status == .queued || status == .downloading || status == .preparing
    }

    public var canResumeOrRetry: Bool {
        status == .paused || status == .waitingWifi || status == .failed
    }

    /// "开始下载" only resumes transfers. Wi-Fi waits and local export failures have separate actions.
    public var canStartFromList: Bool {
        !pendingSave && (status == .paused || status == .failed)
    }

    public var progressFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0, Double(downloadedBytes) / Double(totalBytes)))
    }

    public var progressPercentText: String {
        if totalBytes <= 0 { return "0%" }
        return "\(Int(progressFraction * 100))%"
    }

    public static func byteString(_ bytes: Int64) -> String {
        if bytes < 0 { return "--" }
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.2f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.2f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }

    public var sizeText: String {
        let done = DownloadTask.byteString(downloadedBytes)
        let total = totalBytes > 0 ? DownloadTask.byteString(totalBytes) : "--"
        return "\(done) / \(total)"
    }

    public static func speedText(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond <= 0 { return "0 KB/s" }
        if bytesPerSecond < 1024 { return String(format: "%.0f B/s", bytesPerSecond) }
        if bytesPerSecond < 1024 * 1024 { return String(format: "%.1f KB/s", bytesPerSecond / 1024) }
        return String(format: "%.1f MB/s", bytesPerSecond / (1024 * 1024))
    }

    public var statusText: String {
        switch status {
        case .queued: return "排队中"
        case .downloading: return "下载中"
        case .preparing: return "准备中"
        case .saving: return "保存中…"
        case .pendingAuth: return "待保存授权"
        case .waitingWifi: return "等待 Wi-Fi"
        case .paused:
            return pauseReason == .autoStartOff ? "已暂停（待手动开始）" : "已暂停"
        case .failed:
            return pendingSave ? "保存失败" : "下载失败"
        case .completed: return "已完成"
        }
    }

    public static func formatMinuteTime(_ epochMs: Int64?) -> String {
        guard let ms = epochMs else { return "--" }
        let d = Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
}

public struct AppSettings: Codable, Equatable {
    public var autoDownload: Bool = AppConstants.autoDownloadDefault
    public var defaultQuality: String = AppConstants.defaultQualityDefault
    public var maxConcurrentDownloads: Int = AppConstants.maxConcurrentDownloadsDefault
    // Optional backing value keeps existing Codable settings readable after upgrade.
    private var downloadThreads: Int?
    public var threadsPerDownload: Int {
        get { AppConstants.threadsPerDownloadOptions.contains(downloadThreads ?? 0) ? downloadThreads ?? 0 : 0 }
        set { downloadThreads = newValue }
    }
    public var threadLabel: String { threadsPerDownload == 0 ? "智能分配" : "\(threadsPerDownload) 线程" }
    public var wifiOnly: Bool = AppConstants.wifiOnlyDefault
    public var downloadSeg: String = "active"
    public var theme: String = "system"
    public var snapshotMaxBytes: Int64 = Int64(AppConstants.snapshotDefaultMaxBytes)

    // Developer settings: NO backend Base URL / API Key fields (built-in ParseEngine).
    public var devSimulateUpstreamFailure: Bool = false
}
