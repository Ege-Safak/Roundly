import QuartzCore
import SwiftUI

public struct WallpaperOptions: Equatable, Sendable {
    public var roundTopCorners: Bool
    public var roundBottomCorners: Bool
    public var hideMenuBar: Bool

    public init(roundTopCorners: Bool = true, roundBottomCorners: Bool = true, hideMenuBar: Bool = true) {
        self.roundTopCorners = roundTopCorners
        self.roundBottomCorners = roundBottomCorners
        self.hideMenuBar = hideMenuBar
    }
}

/// The part of the source visible in centered Fill Screen.
struct WallpaperMask {
    fileprivate let crop: CGRect
    let top: CGFloat
    let bottom: CGFloat
    private let options: WallpaperOptions
    private let innerLeft, innerRight, innerTop, innerBottom: CGFloat
    fileprivate let path: CGPath

    init(width: Int, height: Int, display: DisplayGeometry, options: WallpaperOptions = .init()) {
        // A hidden menu bar must not blacken a fractional row at the top of a tall crop.
        var options = options
        if display.menuBar == 0 { options.hideMenuBar = false }
        self.options = options
        let w = CGFloat(width), h = CGFloat(height)
        // Keep the Fill Screen ratio as a fraction until the last division.
        // Rounding the scale first can push an exact row just above an integer.
        let (sourceSpan, displaySpan) = w * display.height < h * display.width
            ? (w, display.width) : (h, display.height)
        func sourcePixels(_ length: CGFloat) -> CGFloat { length * sourceSpan / displaySpan }

        let visibleWidth = sourcePixels(display.width)
        let left = (w - visibleWidth) / 2
        let halfHeight = display.height / 2
        crop = CGRect(x: left, y: h / 2 - sourcePixels(halfHeight),
                      width: visibleWidth, height: sourcePixels(display.height))
        // Measure both edges from the center. Only the black bar needs whole rows.
        top = options.hideMenuBar
            ? ceil(h / 2 - sourcePixels(halfHeight - display.menuBar))
            : crop.minY
        bottom = h / 2 + sourcePixels(halfHeight)
        let rect = CGRect(x: left, y: top, width: visibleWidth, height: max(0, bottom - top))
        let radius = sourcePixels(display.cornerRadius)
        path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
        let extent = radius * CALayer.cornerCurveExpansionFactor(.continuous)
        innerLeft = left + extent
        innerRight = left + visibleWidth - extent
        // A square edge extends the unmodified middle band through that end.
        innerTop = options.roundTopCorners ? top + extent : floor(top)
        innerBottom = options.roundBottomCorners ? bottom - extent : h
    }

    private func contains(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard y >= top || !options.hideMenuBar, y <= bottom || !options.roundBottomCorners else {
            return false
        }
        // The straight bands extend into the cropped margins in the original preset.
        if (y >= innerTop && y <= innerBottom) || (x >= innerLeft && x <= innerRight) {
            return true
        }
        // Extend the first visible corner sample through a partially cropped pixel.
        return path.contains(CGPoint(x: x, y: max(top, y)))
    }

    private func coverage(x: CGFloat, y: CGFloat) -> Double {
        if y + 1 <= top || (options.roundBottomCorners && y >= bottom) { return 0 }
        if x >= innerLeft && x + 1 <= innerRight && y + 1 <= bottom { return 1 }

        let a = contains(x, y), b = contains(x + 1, y)
        let c = contains(x, y + 1), d = contains(x + 1, y + 1)
        if a && b && c && d { return 1 }
        if !a && !b && !c && !d { return 0 }

        // Match the original 16 × 16 subpixel grid only on boundary pixels.
        var count = 0
        for row in 0..<16 {
            let sy = y + (CGFloat(row) + 0.5) / 16
            for column in 0..<16 {
                let sx = x + (CGFloat(column) + 0.5) / 16
                if contains(sx, sy) { count += 1 }
            }
        }
        return Double(count) / 256
    }

    func apply(to pixels: inout Pixels) {
        let firstRow = options.hideMenuBar ? 0 : max(0, Int(floor(top)))
        for row in firstRow..<pixels.height {
            let y = CGFloat(row)
            if y >= innerTop && y + 1 <= innerBottom { continue }
            for column in 0..<pixels.width {
                let fraction = coverage(x: CGFloat(column), y: y)
                pixels.applyMask(at: row * pixels.width + column, keeping: fraction)
            }
        }
    }
}

extension DisplayGeometry {
    public var aspectRatio: CGFloat { width / height }

    /// Use one transform for the original image and its mask, even when ImageIO
    /// rounds the downsampled thumbnail to a slightly different aspect ratio.
    public func previewLayout(for size: CGSize?, in bounds: CGRect,
                              options: WallpaperOptions) -> (imageRect: CGRect, mask: CGPath) {
        let size = size ?? CGSize(width: width, height: height)
        guard let w = Int(exactly: size.width), let h = Int(exactly: size.height),
              w > 0, h > 0, !bounds.isEmpty else { return (.zero, CGMutablePath()) }
        let mask = WallpaperMask(width: w, height: h, display: self, options: options)
        guard mask.bottom > mask.top else { return (.zero, CGMutablePath()) }
        var path = mask.path
        let rect = CGRect(x: mask.crop.minX, y: mask.top, width: mask.crop.width, height: mask.bottom - mask.top)
        let halves = rect.divided(atDistance: rect.height / 2, from: .minYEdge)
        if !options.roundTopCorners {
            path = path.union(CGPath(rect: halves.slice, transform: nil))
        }
        if !options.roundBottomCorners {
            path = path.union(CGPath(rect: halves.remainder, transform: nil))
        }
        var transform = CGAffineTransform(translationX: bounds.minX, y: bounds.minY)
            .scaledBy(x: bounds.width / mask.crop.width, y: bounds.height / mask.crop.height)
            .translatedBy(x: -mask.crop.minX, y: -mask.crop.minY)
        let imageRect = CGRect(origin: .zero, size: size).applying(transform)
        return (imageRect, path.copy(using: &transform) ?? CGMutablePath())
    }
}
