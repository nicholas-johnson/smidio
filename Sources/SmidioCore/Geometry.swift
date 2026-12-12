import CoreGraphics
import Foundation

/// A rectangle as fractions of the frame. The origin is the top left, and each value is in 0...1.
public struct NormalizedRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = NormalizedRect(x: 0, y: 0, width: 1, height: 1)
}

/// Frame geometry. Normalized values use a top-left origin.
public enum Geometry {
    /// Keeps the rectangle inside the canvas. Origin is top-left, values are 0...1.
    public static func clamp(x: Double, y: Double, width: Double, height: Double) -> NormalizedRect {
        let minSide = 0.02
        var w = width.isFinite ? width : minSide
        var h = height.isFinite ? height : minSide
        w = min(max(w, minSide), 1)
        h = min(max(h, minSide), 1)
        var cx = x.isFinite ? x : 0
        var cy = y.isFinite ? y : 0
        cx = min(max(cx, 0), 1 - w)
        cy = min(max(cy, 0), 1 - h)
        return NormalizedRect(x: cx, y: cy, width: w, height: h)
    }

    /// Pixel rect for a render buffer. `flipped` uses a top-left origin (Core Animation with isGeometryFlipped).
    public static func pixelRect(_ rect: NormalizedRect, in size: CGSize, flipped: Bool) -> CGRect {
        let w = rect.width * size.width
        let h = rect.height * size.height
        let x = rect.x * size.width
        let y: CGFloat
        if flipped {
            y = rect.y * size.height
        } else {
            y = (1 - rect.y - rect.height) * size.height
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Default overlay box that keeps the image aspect and sits in the top-right.
    public static func defaultOverlayRect(imageWidth: Int, imageHeight: Int, preset: Preset) -> NormalizedRect {
        let margin = 0.04
        var width = 0.28
        guard imageWidth > 0, imageHeight > 0 else {
            return clamp(x: 0.7, y: margin, width: 0.25, height: 0.25)
        }
        let imageAspect = Double(imageWidth) / Double(imageHeight)
        let canvasW = Double(preset.pixelSize.width)
        let canvasH = Double(preset.pixelSize.height)
        func heightForWidth(_ width: Double) -> Double {
            width * canvasW / (imageAspect * canvasH)
        }
        func widthForHeight(_ height: Double) -> Double {
            height * imageAspect * canvasH / canvasW
        }
        var boxHeight = heightForWidth(width)
        if boxHeight > 0.9 {
            boxHeight = 0.9
            width = widthForHeight(boxHeight)
        }
        if width > 0.9 {
            width = 0.9
            boxHeight = heightForWidth(width)
        }
        let x = 1 - width - margin
        return clamp(x: x, y: margin, width: width, height: boxHeight)
    }

    /// Moves a default overlay down the frame for each track above the first.
    public static func stagger(_ rect: NormalizedRect, lane: Int) -> NormalizedRect {
        guard lane > 0 else { return rect }
        let step = 0.08 * Double(lane)
        if rect.y + step + rect.height <= 1 {
            return clamp(x: rect.x, y: rect.y + step, width: rect.width, height: rect.height)
        }
        return clamp(x: max(0, rect.x - step), y: rect.y, width: rect.width, height: rect.height)
    }
}

/// Scales a video track into the render frame, letterboxing or cropping with the preset's `Fit`.
public enum VideoFit {
    /// Maps source pixels into `viewport`, or the full render frame when `viewport` is omitted.
    public static func transform(
        naturalSize: CGSize,
        preferred: CGAffineTransform,
        renderSize: CGSize,
        viewport: CGRect? = nil,
        mode: Fit
    ) -> CGAffineTransform {
        let box = viewport ?? CGRect(origin: .zero, size: renderSize)
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(preferred)
        let display = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        guard display.width > 1, display.height > 1, box.width > 1, box.height > 1 else {
            return preferred
        }
        let scaleX = box.width / display.width
        let scaleY = box.height / display.height
        let scale = mode == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        let tx = box.origin.x + (box.width - display.width * scale) / 2
        let ty = box.origin.y + (box.height - display.height * scale) / 2
        var t = preferred
        t = t.concatenating(CGAffineTransform(translationX: -oriented.origin.x, y: -oriented.origin.y))
        t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        t = t.concatenating(CGAffineTransform(translationX: tx, y: ty))
        return t
    }
}

/// `single` shows the video lane full frame. `split` shows the video and split lanes together.
public enum FrameLayout: String, Codable, Sendable, Equatable {
    case single
    case split
}

extension Geometry {
    /// Split screen is side by side in landscape and stacked in portrait.
    ///
    /// `progress` runs from 0, one full frame, to 1, a settled split. In between, the second pane
    /// pushes in from the right or the bottom edge and the first pane gives way to it.
    public static func panes(
        layout: FrameLayout,
        canvas: CGSize,
        progress: Double = 1
    ) -> (primary: NormalizedRect, secondary: NormalizedRect?) {
        guard layout == .split else { return (.full, nil) }
        let amount = progress.isFinite ? min(max(progress, 0), 1) : 1
        if canvas.width >= canvas.height {
            let edge = wholePixel(1 - 0.5 * amount, of: canvas.width)
            return (
                NormalizedRect(x: 0, y: 0, width: edge, height: 1),
                NormalizedRect(x: edge, y: 0, width: 0.5, height: 1)
            )
        }
        let edge = wholePixel(1 - 0.5 * amount, of: canvas.height)
        return (
            NormalizedRect(x: 0, y: 0, width: 1, height: edge),
            NormalizedRect(x: 0, y: edge, width: 1, height: 0.5)
        )
    }

    /// Keeps the seam between the panes on a pixel boundary, so neither pane blurs along it.
    private static func wholePixel(_ fraction: Double, of length: CGFloat) -> Double {
        let pixels = Double(length)
        guard pixels >= 1 else { return fraction }
        return (fraction * pixels).rounded() / pixels
    }
}
