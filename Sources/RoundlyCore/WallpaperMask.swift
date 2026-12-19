import QuartzCore
import SwiftUI

package struct WallpaperOptions: Equatable, Sendable {
    package let roundTopCorners: Bool
    package let roundBottomCorners: Bool
    package let hideMenuBar: Bool

    package init(roundTopCorners: Bool = true, roundBottomCorners: Bool = true, hideMenuBar: Bool = true) {
        self.roundTopCorners = roundTopCorners
        self.roundBottomCorners = roundBottomCorners
        self.hideMenuBar = hideMenuBar
    }
}

/// The part of the source visible in centered Fill Screen.
struct WallpaperMask {
    let top: CGFloat
    let bottom: CGFloat
    private let options: WallpaperOptions
    private let innerLeft, innerRight, innerTop, innerBottom: CGFloat
    private let path: CGPath

    init(width: Int, height: Int, display: DisplayGeometry, options: WallpaperOptions = .init()) {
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
        // Measure both edges from the center. Only the black bar needs whole rows.
        top = options.hideMenuBar
            ? ceil(h / 2 - sourcePixels(halfHeight - display.menuBar))
            : h / 2 - sourcePixels(halfHeight)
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
