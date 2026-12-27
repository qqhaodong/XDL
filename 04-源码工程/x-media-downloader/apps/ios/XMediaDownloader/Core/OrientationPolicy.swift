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

    public static func decide(manual: PlayOrientation?, width: Int, height: Int) -> OrientationDecision {
        if let m = manual {
            return OrientationDecision(landscapeMode: (m == .landscape), reasonText: "已手动切换方向")
        }
        switch shape(w: width, h: height) {
        case .landscape:
            return OrientationDecision(landscapeMode: true, reasonText: "宽>高 自动横屏")
        case .portrait:
            return OrientationDecision(landscapeMode: false, reasonText: "高>宽 自动竖屏")
        case .square:
            return OrientationDecision(landscapeMode: false, reasonText: "宽=高 方形默认竖屏")
        }
    }

    public static func shouldCorrectOnFirstFrame(
        firstFrameCorrected: Bool, oldW: Int, oldH: Int, newW: Int, newH: Int, manual: PlayOrientation?
    ) -> Bool {
        guard newW > 0, newH > 0 else { return false }
        guard !firstFrameCorrected else { return false }
        return shape(w: oldW, h: oldH) != shape(w: newW, h: newH)
    }
}
