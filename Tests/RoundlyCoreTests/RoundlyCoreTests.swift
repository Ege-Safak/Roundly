import Foundation
import ImageIO
import XCTest
@testable import RoundlyCore

final class RoundlyCoreTests: XCTestCase {
    private let files = FileManager.default
    private let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try files.removeItem(at: temporary)
    }

    private func referenceDisplay() throws -> DisplayGeometry {
        try DisplayGeometry(size: CGSize(width: 3840, height: 2160), scale: 2, topInset: 30, safeAreaTop: 0)
    }

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Fixtures"))
    }

    private func decode(_ url: URL) throws -> Pixels {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try Pixels(XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    func testMenuBarUsesLargerTopInsetAndDisplayScale() throws {
        let display = try referenceDisplay()
        XCTAssertEqual(display.menuBar, 60)
        XCTAssertEqual(display.cornerRadius, 44)
        let notched = try DisplayGeometry(
            size: CGSize(width: 3024, height: 1964), scale: 2, topInset: 0, safeAreaTop: 37
        )
        XCTAssertEqual(notched.menuBar, 74)
        XCTAssertEqual(notched.cornerRadius, 44)
        let hidden = try DisplayGeometry(
            size: CGSize(width: 1920, height: 1080), scale: 1, topInset: 0, safeAreaTop: 0
        )
        XCTAssertEqual(hidden.menuBar, 0)
        XCTAssertEqual(hidden.cornerRadius, 22)
        XCTAssertThrowsError(try DisplayGeometry(size: .zero, scale: 1, topInset: 30, safeAreaTop: 0))
    }

    func testCenteredFillRoundsBarUpToWholeSourceRows() throws {
        let display = try referenceDisplay()
        let native = WallpaperMask(width: 3840, height: 2160, display: display)
        XCTAssertEqual(native.top, 60)
        XCTAssertEqual(native.bottom, 2160)
        let portrait = WallpaperMask(width: 1080, height: 1920, display: display)
        XCTAssertEqual(portrait.top, 674)
        XCTAssertEqual(portrait.bottom, 1263.75)
        let wide = WallpaperMask(width: 2000, height: 720, display: display)
        XCTAssertEqual(wide.top, 20)
        XCTAssertEqual(wide.bottom, 720)
    }

    // The expected PNGs came from the original 1.1 app on the reference display.
    // Compare decoded samples so an encoder change alone cannot break the test.
    func testOriginalPresetAcrossCropsColorSpacesAndDepths() throws {
        let processor = try WallpaperProcessor(display: referenceDisplay())
        for name in ["tall", "p3", "gray16"] {
            let input = try fixture(name)
            let output = try processor.process(input, directory: temporary)
            XCTAssertEqual(output.url.lastPathComponent, "\(name)-roundly.png")
            let actual = try decode(output.url)
            let expected = try decode(fixture("\(name)-expected"))
            XCTAssertEqual(actual.width, expected.width, name)
            XCTAssertEqual(actual.height, expected.height, name)
            XCTAssertEqual(actual.bits, expected.bits, name)
            XCTAssertEqual(actual.colors, expected.colors, name)
            XCTAssertEqual(actual.hasAlpha, expected.hasAlpha, name)
            XCTAssertTrue(actual.space.copyICCData() == expected.space.copyICCData(), name)
            XCTAssertTrue(actual.bytes == expected.bytes, "\(name) differs from the original app")
        }
    }

    func testEveryModeAppliesToWholeBatchAndPreservesUncheckedRegions() throws {
        // These two fixtures have alpha, different bit depths and different aspect ratios.
        let inputs = try [fixture("p3"), fixture("gray16")]
        let sources = try inputs.map(decode)
        let reference = try [decode(fixture("p3-expected")), decode(fixture("gray16-expected"))]
        for (index, options) in WallpaperOptions.combinations.enumerated() {
            let processor = try WallpaperProcessor(display: referenceDisplay(), options: options)
            let folder = temporary.appendingPathComponent("batch-\(index)")
            let report = processor.run(inputs, directory: folder)
            XCTAssertEqual(report.map(\.isError), [false, false], "\(options)")
            for (i, message) in report.enumerated() {
                let output = try decode(URL(fileURLWithPath: message.text))
                let source = sources[i]
                let info = "\(inputs[i].lastPathComponent), \(options)"
                let row = source.width * source.bytesPerPixel
                let middle = (source.height / 2) * row
                let barEnd = (i == 0 ? 9 : 3) * row
                let original = source.bytes
                let preset = reference[i].bytes
                let samples = output.bytes
                XCTAssertEqual(output.bits, source.bits, info)
                XCTAssertTrue(output.space.copyICCData() == source.space.copyICCData(), info)
                let bottom = options.roundBottomCorners ? preset : original
                XCTAssertTrue(samples[middle...].elementsEqual(bottom[middle...]), info)
                if options.hideMenuBar {
                    XCTAssertTrue(samples[..<barEnd].elementsEqual(preset[..<barEnd]), info)
                    let top = options.roundTopCorners ? preset : original
                    XCTAssertTrue(samples[barEnd..<middle].elementsEqual(top[barEnd..<middle]), info)
                } else if options.roundTopCorners {
                    XCTAssertFalse(samples[..<middle].elementsEqual(original[..<middle]), info)
                    let center = (source.width / 2) * source.bytesPerPixel
                    let pixel = center..<(center + source.bytesPerPixel)
                    XCTAssertTrue(samples[pixel].elementsEqual(original[pixel]), info)
                } else {
                    XCTAssertTrue(samples[..<middle].elementsEqual(original[..<middle]), info)
                }
            }
        }
    }

    func testBatchContinuesAfterFailureAndNeverOverwrites() throws {
        let processor = try WallpaperProcessor(display: referenceDisplay())
        let input = temporary.appendingPathComponent("my photo.png")
        let corrupt = temporary.appendingPathComponent("invalid.png")
        let existing = temporary.appendingPathComponent("my photo-roundly.png")
        let original = try Data(contentsOf: fixture("gray16"))
        let marker = Data("preserve this".utf8)
        try original.write(to: input)
        try marker.write(to: corrupt)
        try marker.write(to: existing)

        let report = processor.run([input, corrupt, input])
        XCTAssertEqual(report.map(\.isError), [false, true, false])
        XCTAssertEqual(try Data(contentsOf: input), original)
        XCTAssertEqual(try Data(contentsOf: existing), marker)
        let names = try files.contentsOfDirectory(atPath: temporary.path)
        XCTAssertEqual(Set(names), [
            "my photo.png", "invalid.png", "my photo-roundly.png",
            "my photo-roundly-2.png", "my photo-roundly-3.png"
        ])
    }

    @MainActor
    func testTruncatedJPEGIsRejectedAndBatchContinues() async throws {
        let image = try decode(fixture("tall")).makeImage()
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, "public.jpeg" as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationEmbedThumbnail: true] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        // The thumbnail has its own end marker. Only the main image's marker
        // should count, and a complete photo can have data after that marker.
        let jpeg = Data(referencing: data)
        let partial = temporary.appendingPathComponent("partial.jpg")
        let missingEnd = temporary.appendingPathComponent("missing-end.jpg")
        let complete = temporary.appendingPathComponent("complete.jpg")
        try jpeg.prefix(jpeg.count / 2).write(to: partial)
        try jpeg.dropLast(2).write(to: missingEnd)
        try (jpeg + Data([0, 0])).write(to: complete)

        for url in [partial, missingEnd, complete] {
            let preview = await Thumbnail.load(url)
            XCTAssertEqual(preview != nil, url == complete, url.lastPathComponent)
        }

        let processor = try WallpaperProcessor(display: referenceDisplay())
        let folder = temporary.appendingPathComponent("Exports")
        let messages = processor.run([partial, missingEnd, complete], directory: folder)
        XCTAssertEqual(messages.map(\.isError), [true, true, false])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["complete-roundly.png"])
    }

    func testMultiPageTIFFExportsOnlyFirstPageAndReportsIt() throws {
        let first = try decode(fixture("tall"))
        let input = temporary.appendingPathComponent("pages.tiff")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            input as CFURL, "public.tiff" as CFString, 2, nil
        ))
        CGImageDestinationAddImage(destination, try first.makeImage(), nil)
        CGImageDestinationAddImage(destination, try decode(fixture("p3")).makeImage(), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let processor = try WallpaperProcessor(display: referenceDisplay())
        let messages = processor.run([input])
        guard messages.count == 2, case .note = messages[0], case .saved(let path) = messages[1] else {
            return XCTFail("Expected a first-page notice and a saved file, got \(messages)")
        }
        let output = try decode(URL(fileURLWithPath: path))
        let expected = try decode(fixture("tall-expected"))
        XCTAssertEqual(output.width, first.width)
        XCTAssertEqual(output.height, first.height)
        XCTAssertTrue(output.bytes == expected.bytes)
    }

    func testPremultipliedBGRARequiresExactConversionToStraightAlpha() throws {
        func decodePixel(_ bytes: [UInt8]) throws -> Pixels {
            let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
            let image = try XCTUnwrap(CGImage(
                width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [alpha, .byteOrder32Little],
                provider: XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)), decode: nil,
                shouldInterpolate: false, intent: .defaultIntent
            ))
            return try Pixels(image)
        }

        var pixel = try decodePixel([17, 51, 85, 85])
        XCTAssertEqual(pixel.bytes, [255, 153, 51, 85])
        pixel.applyMask(at: 0, keeping: 0.5)
        XCTAssertEqual(pixel.bytes, [64, 38, 13, 170])
        XCTAssertThrowsError(try decodePixel([1, 1, 1, 128]))
    }

    func testPNGCompactionPreservesEverySampleAndSkipsAlreadyCompactData() throws {
        for name in ["p3", "gray16", "tall"] {
            let file = try fixture(name)
            let input = try Data(contentsOf: file)
            let pixels = try decode(file)
            let scanBytes = (pixels.width * pixels.bytesPerPixel + 1) * pixels.height
            let compact = try XCTUnwrap(PNGEncoder.compact(input, scanBytes: scanBytes))
            XCTAssertLessThan(compact.count, input.count)
            XCTAssertNil(PNGEncoder.compact(compact, scanBytes: scanBytes))
            XCTAssertNil(PNGEncoder.compact(input, scanBytes: scanBytes - 1))
            let output = temporary.appendingPathComponent(file.lastPathComponent)
            try compact.write(to: output)
            let decoded = try decode(output)
            XCTAssertEqual(decoded.bits, pixels.bits)
            XCTAssertTrue(decoded.bytes == pixels.bytes)
            XCTAssertTrue(decoded.space.copyICCData() == pixels.space.copyICCData())
        }
    }

    @MainActor
    func testRotatedTIFFSwapsDimensionsAndDPI() async throws {
        let image = try decode(fixture("tall")).makeImage()
        let input = temporary.appendingPathComponent("rotated.tiff")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            input as CFURL, "public.tiff" as CFString, 1, nil
        ))
        let properties: [CFString: Int] = [
            kCGImagePropertyOrientation: 6, kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 108
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let processor = try WallpaperProcessor(display: referenceDisplay())
        let output = try processor.process(input)
        let loaded = await Thumbnail.load(input)
        let thumbnail = try XCTUnwrap(loaded)
        XCTAssertEqual(thumbnail.size, CGSize(width: image.height, height: image.width))
        XCTAssertEqual(thumbnail.image.width, image.height)
        XCTAssertEqual(thumbnail.image.height, image.width)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(output.url as CFURL, nil))
        let result = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(result[kCGImagePropertyPixelWidth] as? Int, image.height)
        XCTAssertEqual(result[kCGImagePropertyPixelHeight] as? Int, image.width)
        XCTAssertEqual(try XCTUnwrap(result[kCGImagePropertyDPIWidth] as? Double), 108, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(result[kCGImagePropertyDPIHeight] as? Double), 144, accuracy: 0.1)
    }

    func testAllEXIFOrientations() throws {
        // The fourth byte of each row is padding and should never be read.
        let data = Data([1, 2, 3, 255, 4, 5, 6, 255])
        let image = try XCTUnwrap(CGImage(
            width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
            provider: XCTUnwrap(CGDataProvider(data: data as CFData)), decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        ))
        let expected: [[UInt8]] = [
            [1, 2, 3, 4, 5, 6], [3, 2, 1, 6, 5, 4],
            [6, 5, 4, 3, 2, 1], [4, 5, 6, 1, 2, 3],
            [1, 4, 2, 5, 3, 6], [4, 1, 5, 2, 6, 3],
            [6, 3, 5, 2, 4, 1], [3, 6, 2, 5, 1, 4]
        ]
        for number in 1...8 {
            let orientation = try XCTUnwrap(CGImagePropertyOrientation(rawValue: UInt32(number)))
            let pixels = try Pixels(image, orientation: orientation)
            XCTAssertEqual(pixels.width, number < 5 ? 3 : 2)
            XCTAssertEqual(pixels.height, number < 5 ? 2 : 3)
            XCTAssertEqual(pixels.bytes, expected[number - 1])
        }
    }
}
