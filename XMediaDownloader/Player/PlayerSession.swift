import Foundation

public enum PlayerPhase: Equatable {
    case loading
    case buffering
    case playing
    case paused
    case error(String)
}

public struct PlayerItem: Identifiable, Equatable {
    public var id: String
    public var title: String
    public var videoIndex: Int // 1..N within current video owner scope (maps to media_index)
    public var width: Int
    public var height: Int
    public var posterUrl: String?
    public var localTask: DownloadTask?
    public var localFileURL: URL?
    public var directCdnUrl: String?
    public var quality: String
    public var tweetId: String
    public var tweetUrl: String
    public var originTab: String

    public init(
        id: String = UUID().uuidString,
        title: String,
        videoIndex: Int,
        width: Int,
        height: Int,
        posterUrl: String?,
        localTask: DownloadTask? = nil,
        localFileURL: URL? = nil,
        directCdnUrl: String? = nil,
        quality: String = "best",
        tweetId: String,
        tweetUrl: String,
        originTab: String = "home"
    ) {
        self.id = id
        self.title = title
        self.videoIndex = videoIndex
        self.width = width
        self.height = height
        self.posterUrl = posterUrl
        self.localTask = localTask
        self.localFileURL = localFileURL
        self.directCdnUrl = directCdnUrl
        self.quality = quality
        self.tweetId = tweetId
        self.tweetUrl = tweetUrl
        self.originTab = originTab
    }

    public var isLocalSource: Bool { localTask != nil || localFileURL != nil }
}

/// Single session instance shared across orientation changes (never rebuilt on landscape/portrait toggle).
@MainActor
public final class PlayerSession {
    public let sessionId = UUID().uuidString
    public var items: [PlayerItem]
    public var index: Int = 0

    public var landscapeMode: Bool = false
    public var manualOrientation: PlayOrientation?
    public var firstFrameCorrected: Bool = false

    public var phase: PlayerPhase = .loading
    public var reasonText: String = ""
    public var positionMs: Int64 = 0
    public var durationMs: Int64 = 0
    public var isMuted: Bool = false
    public var rateValue: Float = 1.0
    public var controlsVisible: Bool = true
    public var currentStreamURLString: String = ""

    public var isClosing: Bool = false
    public var closeRequested: Bool = false
    public var lastPlayPositionMs: Int64 = 0

    // Callbacks wired by PlayerViewController / presenter
    public var onStateChanged: (() -> Void)?
    public var onApplyLandscapeOrientation: ((Bool) -> Void)?
    public var onRequestReleaseEngine: (() -> Void)?
    public var onRequestLoadAndPlay: ((_ item: PlayerItem, _ resumePositionMs: Int64) -> Void)?
    public var onCloseSequenceRequested: (() -> Void)?

    public init(items: [PlayerItem], initialVideoIndex: Int) {
        self.items = items.isEmpty ? [] : items
        // initialVideoIndex is 1-based videoIndex within items; fallback to first item
        if let idx = items.firstIndex(where: { $0.videoIndex == initialVideoIndex }) {
            self.index = idx
        } else {
            self.index = 0
        }
        if !items.isEmpty {
            // 打开播放器一律默认竖屏，绝不按视频宽高比自动横屏；横屏仅由用户点击按钮决定
            self.landscapeMode = false
            self.reasonText = "默认竖屏 · 可手动切换横屏"
        }
    }

    public var currentItem: PlayerItem? {
        guard items.indices.contains(index) else { return nil }
        return items[index]
    }

    public var engineName: String { AppConstants.iosEngineName } // MobileVLCKit

    public var manualToggleButtonTitle: String {
        landscapeMode ? "⇄ 竖屏" : "⇄ 横屏"
    }

    public var hasMultipleVideos: Bool { items.count > 1 }

    public func closeOnce() {
        guard !isClosing else { return }
        closeRequested = true
        onCloseSequenceRequested?()
    }

    public func notifyState() {
        onStateChanged?()
    }

    public func applyAutoOrientation() {
        guard let item = currentItem else { return }
        let decision = PlayerOrientationPolicy.decide(manual: manualOrientation, width: item.width, height: item.height)
        setLandscapeMode(decision.landscapeMode, reason: decision.reasonText)
    }

    public func setLandscapeMode(_ landscape: Bool, reason: String) {
        let changed = (landscapeMode != landscape)
        landscapeMode = landscape
        reasonText = reason
        if changed { onApplyLandscapeOrientation?(landscape) }
        notifyState()
    }

    public func toggleManualOrientation() {
        let target: PlayOrientation = landscapeMode ? .portrait : .landscape
        manualOrientation = target
        applyAutoOrientation()
    }

    public func switchToVideo(at newIndex: Int) {
        guard newIndex >= 0 && newIndex < items.count, newIndex != index else { return }
        onRequestReleaseEngine?() // stop old stream, do NOT close player window
        index = newIndex
        // 用户手动选择的方向在本次播放会话内跨视频保持；未手动选择则始终保持竖屏（不按宽高比跳变）
        firstFrameCorrected = true
        positionMs = 0
        lastPlayPositionMs = 0
        phase = .loading
        applyAutoOrientation()
        if let item = currentItem {
            onRequestLoadAndPlay?(item, 0)
        }
        notifyState()
    }

    public func nextVideo() {
        if index + 1 < items.count { switchToVideo(at: index + 1) }
    }

    public func previousVideo() {
        if index - 1 >= 0 { switchToVideo(at: index - 1) }
    }

    public func onDecoderReportedSize(width w: Int, height h: Int) {
        guard w > 0, h > 0, items.indices.contains(index) else { return }
        // 仅更新分辨率展示，绝不因解码器上报宽高比而改变横竖屏
        items[index].width = w
        items[index].height = h
        firstFrameCorrected = true
        notifyState()
    }

    public func subtitleText() -> String {
        let w = currentItem?.width ?? 0
        let h = currentItem?.height ?? 0
        let dim = (w > 0 && h > 0) ? "\(w)×\(h) · " : ""
        return "\(dim)\(reasonText)"
    }
}
