import CoreGraphics
import Foundation
import ImageIO

extension CGImagePropertyOrientation {
    var swapsAxes: Bool {
        switch self {
        case .left, .leftMirrored, .right, .rightMirrored: true
        default: false
        }
    }

    /// Source byte offsets for reading upright pixels, including any row padding.
    fileprivate func scanOrder(for image: CGImage) -> (start: Int, column: Int, row: Int) {
        let dx = image.bitsPerPixel / 8, dy = image.bytesPerRow
        let right = (image.width - 1) * dx, bottom = (image.height - 1) * dy
        switch self {
        case .upMirrored: return (right, -dx, dy)
        case .down: return (bottom + right, -dx, -dy)
        case .downMirrored: return (bottom, dx, -dy)
        case .leftMirrored: return (0, dy, dx)
        case .right: return (bottom, -dy, dx)
        case .rightMirrored: return (bottom + right, -dy, -dx)
        case .left: return (right, dy, -dx)
        default: return (0, dx, dy)
        }
    }
}

/// Upright RGB or gray samples with optional straight alpha last. Reading the
/// provider directly avoids color conversions and rounding from drawing into a context.
struct Pixels {
    let width: Int
    let height: Int
    let bits: Int
    let colors: Int
    let hasAlpha: Bool
    let space: CGColorSpace
    // Packed PNG samples. Keep 8-bit images at one byte per sample throughout
    // decoding, masking and verification. 16-bit channels use PNG byte order.
    private(set) var bytes = [UInt8]()

    var channels: Int { colors + (hasAlpha ? 1 : 0) }
    var bytesPerPixel: Int { channels * (bits / 8) }
    private var maximum: UInt16 { bits == 8 ? 255 : .max }

    init(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) throws {
        guard let space = image.colorSpace, space.model == .rgb || space.model == .monochrome else {
            throw Failure("This image is not RGB or grayscale. Export an RGB image first.")
        }
        let bits = image.bitsPerComponent
        guard (bits == 8 || bits == 16), !image.bitmapInfo.contains(.floatComponents) else {
            throw Failure("Use an 8/16-bit RGB or grayscale source to preserve the samples in a PNG.")
        }
        guard let data = image.dataProvider?.data else {
            throw Failure("Could not decode the image pixels.")
        }

        let colors = space.numberOfComponents
        let alpha = image.alphaInfo
        let premultiplied = alpha == .premultipliedFirst || alpha == .premultipliedLast
        let hasAlpha = premultiplied || alpha == .first || alpha == .last
        let alphaFirst = alpha == .first || alpha == .premultipliedFirst || alpha == .noneSkipFirst
        let components = image.bitsPerPixel / bits
        let pixelBytes = image.bitsPerPixel / 8
        let rowBytes = image.bytesPerRow
        guard alpha != .alphaOnly, image.bitsPerPixel % bits == 0,
              components == colors + 1 || (components == colors && alpha == .none),
              rowBytes > 0, image.width <= rowBytes / pixelBytes,
              image.height <= CFDataGetLength(data) / rowBytes else {
            throw Failure("Unsupported image channel layout.")
        }

        width = orientation.swapsAxes ? image.height : image.width
        height = orientation.swapsAxes ? image.width : image.height
        self.bits = bits
        self.colors = colors
        self.hasAlpha = hasAlpha
        self.space = space

        let order = image.bitmapInfo.intersection(.byteOrderMask)
        let reversed = bits == 8 && components == 4 && order == .byteOrder32Little
        let littleEndian = order == .byteOrder16Little
        let alphaIndex = alphaFirst ? 0 : colors
        let colorIndices = alphaFirst ? 1..<(colors + 1) : 0..<colors
        let scan = orientation.scanOrder(for: image)
        let maxValue = maximum
        bytes = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        var sample = 0
        // Read the provider in place. Bridging CFData to Data can copy the entire bitmap.
        try withExtendedLifetime(data) {
            let source = UnsafeRawBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data))
            func read(_ pixel: Int, _ component: Int) -> UInt16 {
                if bits == 8 {
                    return UInt16(source[pixel + (reversed ? 3 - component : component)])
                }
                let word = source.loadUnaligned(fromByteOffset: pixel + component * 2, as: UInt16.self)
                return littleEndian ? UInt16(littleEndian: word) : UInt16(bigEndian: word)
            }

            for y in 0..<height {
                let row = scan.start + y * scan.row
                for x in 0..<width {
                    let pixel = row + x * scan.column
                    let opacity = hasAlpha ? read(pixel, alphaIndex) : maxValue
                    for c in colorIndices {
                        let value = read(pixel, c)
                        self[sample] = premultiplied ? try unpremultiply(value, alpha: opacity) : value
                        sample += 1
                    }
                    if hasAlpha {
                        self[sample] = opacity
                        sample += 1
                    }
                }
            }
        }
    }

    private subscript(sample: Int) -> UInt16 {
        get {
            if bits == 8 { return UInt16(bytes[sample]) }
            return UInt16(bytes[2 * sample]) << 8 | UInt16(bytes[2 * sample + 1])
        }
        set {
            if bits == 8 {
                bytes[sample] = UInt8(newValue)
            } else {
                bytes[2 * sample] = UInt8(newValue >> 8)
                bytes[2 * sample + 1] = UInt8(truncatingIfNeeded: newValue)
            }
        }
    }

    private func unpremultiply(_ value: UInt16, alpha: UInt16) throws -> UInt16 {
        guard alpha > 0, alpha < maximum else { return value }
        let scaled = Int(value) * Int(maximum)
        guard value <= alpha, scaled % Int(alpha) == 0 else {
            throw Failure("This premultiplied image requires rounding. Use a straight-alpha PNG or an opaque source.")
        }
        return UInt16(scaled / Int(alpha))
    }

    /// Overlay black while preserving straight alpha in the output.
    mutating func applyMask(at pixel: Int, keeping fraction: Double) {
        guard fraction < 1 else { return }
        let start = pixel * channels
        let end = start + colors
        let maxValue = Double(maximum)
        let alpha = hasAlpha ? Double(self[end]) / maxValue : 1
        // Black contributes positive opacity whenever the pixel is masked.
        let outAlpha = 1 - fraction * (1 - alpha)
        for i in start..<end {
            let result = Double(self[i]) * fraction * alpha / outAlpha
            self[i] = UInt16(result.rounded())
        }
        if hasAlpha { self[end] = UInt16((maxValue * outAlpha).rounded()) }
    }

    func makeImage() throws -> CGImage {
        let alpha: CGImageAlphaInfo = hasAlpha ? .last : .none
        var info = CGBitmapInfo(rawValue: alpha.rawValue)
        if bits == 16 { info.insert(.byteOrder16Big) }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: bits,
                bitsPerPixel: bits * channels, bytesPerRow: width * bytesPerPixel,
                space: space, bitmapInfo: info, provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent
              ) else {
            throw Failure("Could not create the PNG image.")
        }
        return image
    }
}
