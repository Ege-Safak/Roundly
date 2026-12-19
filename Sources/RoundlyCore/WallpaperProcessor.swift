import Foundation
import ImageIO
import UniformTypeIdentifiers

package struct WallpaperProcessor: Sendable {
    let display: DisplayGeometry
    let options: WallpaperOptions

    package init(display: DisplayGeometry, options: WallpaperOptions = .init()) {
        self.display = display
        self.options = options
    }

    struct Output {
        let url: URL
        let usedFirstFrame: Bool
    }

    /// Work on one image at a time so large batches do not retain decoded images.
    func process(_ input: URL, directory: URL? = nil) throws -> Output {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw Failure("Could not decode this image.")
            }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            let rawOrientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
            let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
            let xDPI = properties[kCGImagePropertyDPIWidth]
            let yDPI = properties[kCGImagePropertyDPIHeight]
            var metadata: [CFString: Any] = [kCGImagePropertyOrientation: 1]
            metadata[kCGImagePropertyDPIWidth] = orientation.swapsAxes ? yDPI : xDPI
            metadata[kCGImagePropertyDPIHeight] = orientation.swapsAxes ? xDPI : yDPI

            var pixels = try Pixels(image, orientation: orientation)
            let mask = WallpaperMask(width: pixels.width, height: pixels.height, display: display, options: options)
            mask.apply(to: &pixels)

            let folder = directory ?? input.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let temporary = folder.appendingPathComponent(".\(UUID().uuidString).png")
            defer { try? FileManager.default.removeItem(at: temporary) }

            try encode(pixels, to: temporary, metadata: metadata)
            try verify(temporary, against: pixels)
            let stem = input.deletingPathExtension().lastPathComponent + "-roundly"
            let url = try moveToUnusedName(temporary, in: folder, stem: stem)
            return Output(url: url, usedFirstFrame: CGImageSourceGetCount(source) > 1)
        }
    }

    private func encode(_ pixels: Pixels, to url: URL, metadata: [CFString: Any]) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw Failure("Cannot write in \(url.deletingLastPathComponent().path).")
        }
        CGImageDestinationAddImage(destination, try pixels.makeImage(), metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure("PNG encoding failed.") }
    }

    private func verify(_ url: URL, against expected: Pixels) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let decoded = try? Pixels(image),
              decoded.width == expected.width, decoded.height == expected.height,
              decoded.bits == expected.bits, decoded.colors == expected.colors,
              decoded.hasAlpha == expected.hasAlpha, decoded.values == expected.values else {
            throw Failure("PNG pixel verification failed. No output was kept.")
        }
        guard expected.space.copyICCData() == decoded.space.copyICCData() else {
            throw Failure("PNG color profile verification failed. No output was kept.")
        }
    }

    private func moveToUnusedName(_ temporary: URL, in folder: URL, stem: String) throws -> URL {
        var index = 1
        while true {
            let name = index == 1 ? stem : "\(stem)-\(index)"
            let output = folder.appendingPathComponent(name).appendingPathExtension("png")
            do {
                try FileManager.default.moveItem(at: temporary, to: output)
                return output
            } catch CocoaError.fileWriteFileExists {
                index += 1
            }
        }
    }
}
