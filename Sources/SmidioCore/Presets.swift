import CoreGraphics
import Foundation

public enum Fit: String, Sendable, Equatable {
    /// Letterbox the source inside the frame.
    case fit
    /// Crop the source so it covers the frame.
    case fill
}

public enum Orientation: String, Codable, Sendable, Equatable {
    case landscape
    case portrait
}

public enum Preset: String, Codable, CaseIterable, Sendable, Equatable {
    case youtube
    case shorts
    case tiktok

    public var pixelSize: CGSize {
        switch self {
        case .youtube:
            CGSize(width: 1920, height: 1080)
        case .shorts, .tiktok:
            CGSize(width: 1080, height: 1920)
        }
    }

    public var fps: Int { 30 }

    public var orientation: Orientation {
        pixelSize.width >= pixelSize.height ? .landscape : .portrait
    }

    public var fit: Fit {
        switch self {
        case .youtube:
            .fit
        case .shorts, .tiktok:
            .fill
        }
    }

    public var videoBitsPerSecond: Int { 8_000_000 }
    public var audioBitsPerSecond: Int { 192_000 }
}
