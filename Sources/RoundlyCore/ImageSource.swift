import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The preview and the full-resolution PNG must use the same upright dimensions.
struct ImageSource {
    fileprivate let source: CGImageSource
    fileprivate let properties: [CFString: Any]
    fileprivate let orientation: CGImagePropertyOrientation

    init(_ url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw Failure("Could not decode this image.")
        }
        // Some ImageIO decoders fill missing JPEG rows with gray and report success.
        if CGImageSourceGetType(source) as String? == UTType.jpeg.identifier {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard Self.hasJPEGEndMarker(data) else { throw Failure("The image is incomplete or damaged.") }
        }
        self.source = source
        properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let raw = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up
    }

    private static func hasJPEGEndMarker(_ data: Data) -> Bool {
        // Skip length-prefixed headers, including EXIF thumbnails with their own
        // end marker. Auxiliary data may follow the main image's end marker.
        var offset = 2 // Start of image
        while offset + 3 < data.count, data[offset] == 0xff {
            let marker = data[offset + 1]
            if marker == 0xff { offset += 1; continue } // Fill byte
            let length = Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            guard length >= 2 else { return false }
            offset += 2 + length
            if marker == 0xda { // Start of scan
                guard offset < data.count else { return false }
                return data.range(of: Data([0xff, 0xd9]), options: .backwards, in: offset..<data.count) != nil
            }
        }
        return false
    }

    func firstFrame() throws -> (pixels: Pixels, metadata: [CFString: Any], hasMultipleFrames: Bool) {
        let x = properties[kCGImagePropertyDPIWidth], y = properties[kCGImagePropertyDPIHeight]
        var metadata: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        metadata[kCGImagePropertyDPIWidth] = orientation.swapsAxes ? y : x
        metadata[kCGImagePropertyDPIHeight] = orientation.swapsAxes ? x : y
        return (try pixels(), metadata, CGImageSourceGetCount(source) > 1)
    }

    func pixels() throws -> Pixels {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Failure("Could not decode this image.")
        }
        // ImageIO can return a partial image and report an unexpected EOF only
        // after the data provider has decoded the full-resolution samples.
        let pixels = try Pixels(image, orientation: orientation)
        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Failure("The image is incomplete or damaged.")
        }
        return pixels
    }
}

public struct Thumbnail: Sendable {
    public let image: CGImage
    public let size: CGSize

    public static func load(_ url: URL) async -> Thumbnail? {
        let settings: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 1600,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard !Task.isCancelled, let input = try? ImageSource(url),
              let width = input.properties[kCGImagePropertyPixelWidth] as? Int,
              let height = input.properties[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(input.source, 0, settings as CFDictionary)
        else { return nil }
        let size = input.orientation.swapsAxes ? CGSize(width: height, height: width)
                                              : CGSize(width: width, height: height)
        return Thumbnail(image: image, size: size)
    }
}
