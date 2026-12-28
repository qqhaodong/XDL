import Foundation

public enum VideoShape: String, Codable {
    case landscape, portrait, square
}

public enum PlayOrientation: String, Codable {
    case landscape, portrait
}

public struct OrientationDecision: Equatable {
    public let landscapeMode: Bool
    public let reasonText: String
}

public enum PlayerOrientationPolicy {
    public static func shape(w: Int, h: Int) -> VideoShape {
        guard w > 0, h > 0 else { return .square } // Unknown size -> default portrait
        if w > h { return .landscape }
        if h > w { return .portrait }
        return .square
    }

    /// 横竖屏完全由用户决定：不再按视频宽高比自动横屏，未手动指定时一律保持竖屏
    public static func decide(manual: PlayOrientation?, width: Int, height: Int) -> OrientationDecision {
        if let m = manual {
            return OrientationDecision(landscapeMode: (m == .landscape), reasonText: "已手动切换方向")
        }
        return OrientationDecision(landscapeMode: false, reasonText: "默认竖屏 · 可手动切换横屏")
    }

    /// 首帧真实宽高不再触发自动改方向（保留方法签名兼容旧调用，恒为 false）
    public static func shouldCorrectOnFirstFrame(
        firstFrameCorrected: Bool, oldW: Int, oldH: Int, newW: Int, newH: Int, manual: PlayOrientation?
    ) -> Bool {
        return false
    }
}
