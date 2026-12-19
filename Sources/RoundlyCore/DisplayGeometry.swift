import AppKit

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// All measurements are in backing pixels on the primary display.
package struct DisplayGeometry: Sendable {
    let width: CGFloat
    let height: CGFloat
    let menuBar: CGFloat
    let cornerRadius: CGFloat

    @MainActor
    package static func current() throws -> Self {
        guard let screen = NSScreen.screens.first else {
            throw Failure("No active display was found. Run Roundly from your macOS desktop.")
        }
        let frame = screen.frame
        return try Self(
            size: screen.convertRectToBacking(frame).size,
            scale: screen.backingScaleFactor,
            topInset: frame.maxY - screen.visibleFrame.maxY,
            safeAreaTop: screen.safeAreaInsets.top
        )
    }

    init(size: CGSize, scale: CGFloat, topInset: CGFloat, safeAreaTop: CGFloat) throws {
        guard size.width > 0, size.height > 0, scale > 0 else {
            throw Failure("The primary display reported an invalid resolution.")
        }
        width = size.width
        height = size.height
        menuBar = min(max(0, topInset, safeAreaTop) * scale, height)
        cornerRadius = 22 * scale
    }
}
