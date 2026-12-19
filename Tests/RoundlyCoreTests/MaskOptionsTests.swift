import CoreGraphics
import Foundation
import XCTest
@testable import RoundlyCore

final class MaskOptionsTests: XCTestCase {
    private func whiteImage(_ width: Int, _ height: Int) throws -> Pixels {
        let data = Data(repeating: 255, count: width * height)
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
            provider: XCTUnwrap(CGDataProvider(data: data as CFData)), decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        ))
        return try Pixels(image)
    }

    func testDefaultsKeepOriginalPreset() {
        let defaults = WallpaperOptions()
        XCTAssertTrue(defaults.roundTopCorners)
        XCTAssertTrue(defaults.roundBottomCorners)
        XCTAssertTrue(defaults.hideMenuBar)
    }

    func testWholeRowBoundariesDoNotRoundUpAnExtraPixel() throws {
        let hidden = try DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 0, safeAreaTop: 0
        )
        var pixels = try whiteImage(320, 169)
        let barOnly = WallpaperOptions(roundTopCorners: false, roundBottomCorners: false)
        WallpaperMask(width: 320, height: 169, display: hidden, options: barOnly).apply(to: &pixels)
        XCTAssertTrue(pixels.bytes.allSatisfy { $0 == 255 })

        let display = try DisplayGeometry(
            size: CGSize(width: 3840, height: 2160), scale: 2, topInset: 30, safeAreaTop: 0
        )
        // Half a cropped row plus 56.5 rows of menu bar.
        XCTAssertEqual(WallpaperMask(width: 3616, height: 2035, display: display).top, 57)
    }

    func testAutoHiddenMenuBarLeavesFractionalCropUntouched() throws {
        let hidden = try DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 0, safeAreaTop: 0
        )
        let barOnly = WallpaperOptions(roundTopCorners: false, roundBottomCorners: false)
        var pixels = try whiteImage(341, 405)
        let mask = WallpaperMask(width: 341, height: 405, display: hidden, options: barOnly)
        mask.apply(to: &pixels)
        XCTAssertTrue(pixels.bytes.allSatisfy { $0 == 255 })
        let frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let preview = hidden.previewLayout(for: CGSize(width: 341, height: 405), in: frame, options: barOnly).mask
        XCTAssertEqual(preview.boundingBoxOfPath.minY, frame.minY, accuracy: 0.001)
    }

    func testAllModesAtScreenEdgesAndFractionalCrops() throws {
        let standard = try DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 30, safeAreaTop: 0
        )
        let notched = try DisplayGeometry(
            size: CGSize(width: 512, height: 320), scale: 2, topInset: 0, safeAreaTop: 37
        )
        let autoHidden = try DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 0, safeAreaTop: 0
        )
        // Expected crop edges are measured in source pixels, before the bar.
        try checkModes(standard, width: 320, height: 180, crop: CGRect(x: 0, y: 0, width: 320, height: 180), barEnd: 30)
        try checkModes(notched, width: 512, height: 320, crop: CGRect(x: 0, y: 0, width: 512, height: 320), barEnd: 74)
        try checkModes(autoHidden, width: 320, height: 180, crop: CGRect(x: 0, y: 0, width: 320, height: 180), barEnd: 0)
        try checkModes(standard, width: 341, height: 405,
                       crop: CGRect(x: 0, y: 106.59375, width: 341, height: 191.8125), barEnd: 139)
        let visibleWidth: CGFloat = 181 * 16 / 9
        try checkModes(standard, width: 447, height: 181,
                       crop: CGRect(x: (447 - visibleWidth) / 2, y: 0, width: visibleWidth, height: 181), barEnd: 31)
    }

    private func checkModes(_ display: DisplayGeometry, width: Int, height: Int, crop: CGRect, barEnd: Int) throws {
        let source = try whiteImage(width, height)
        let left = Int(ceil(crop.minX)), right = Int(floor(crop.maxX)) - 1
        let center = width / 2
        let middle = Int(crop.midY)
        let last = Int(floor(crop.maxY)) - 1
        for options in WallpaperOptions.combinations {
            var pixels = source
            let mask = WallpaperMask(width: width, height: height, display: display, options: options)
            mask.apply(to: &pixels)
            let info = "\(width)×\(height), bar end \(barEnd), \(options)"
            let first = options.hideMenuBar ? barEnd : Int(floor(crop.minY))
            XCTAssertEqual(mask.top, options.hideMenuBar ? CGFloat(barEnd) : crop.minY, accuracy: 0.00001, info)
            func value(_ x: Int, _ y: Int) -> UInt8 { pixels.bytes[y * width + x] }

            // Neither the bar nor a fractional crop may darken the top center when unchecked.
            XCTAssertTrue((0...last).allSatisfy { y in
                value(center, y) == (options.hideMenuBar && y < barEnd ? 0 : 255)
            }, info)
            if options.hideMenuBar {
                XCTAssertTrue(pixels.bytes.prefix(width * barEnd).allSatisfy { $0 == 0 }, info)
            } else {
                XCTAssertTrue(pixels.bytes.prefix(width * first).allSatisfy { $0 == 255 }, info)
            }
            for x in [left, right] {
                XCTAssertEqual(value(x, first), options.roundTopCorners ? 0 : 255, info)
                XCTAssertEqual(value(x, middle), 255, info)
                XCTAssertEqual(value(x, last), options.roundBottomCorners ? 0 : 255, info)
            }
            let visibleTop = pixels.bytes[(first * width)..<(middle * width)]
            let visibleBottom = pixels.bytes[(middle * width)..<((last + 1) * width)]
            for (region, rounded) in [(visibleTop, options.roundTopCorners), (visibleBottom, options.roundBottomCorners)] {
                if rounded {
                    XCTAssertTrue(region.contains { 0 < $0 && $0 < 255 }, "Missing antialiasing: \(info)")
                } else {
                    XCTAssertTrue(region.allSatisfy { $0 == 255 }, info)
                }
            }
            if !options.roundBottomCorners {
                XCTAssertTrue(pixels.bytes.suffix(from: middle * width).allSatisfy { $0 == 255 }, info)
            }
        }
    }

    func testUnhiddenTopCornersAreOriginalCurvesMovedToScreenEdge() throws {
        let display = try DisplayGeometry(
            size: CGSize(width: 640, height: 360), scale: 2, topInset: 30, safeAreaTop: 0
        )
        var original = try whiteImage(640, 360)
        var visible = original
        WallpaperMask(width: 640, height: 360, display: display).apply(to: &original)
        WallpaperMask(width: 640, height: 360, display: display, options: .init(hideMenuBar: false))
            .apply(to: &visible)
        let offset = 60 * original.width
        let end = 80 * original.width
        XCTAssertTrue(visible.bytes[..<end].elementsEqual(original.bytes[offset..<(offset + end)]))
        XCTAssertTrue(visible.bytes.suffix(end).elementsEqual(original.bytes.suffix(end)))
    }
}

extension WallpaperOptions {
    static let combinations = (0..<8).map { bits in
        WallpaperOptions(roundTopCorners: bits & 1 != 0, roundBottomCorners: bits & 2 != 0, hideMenuBar: bits & 4 != 0)
    }
}
