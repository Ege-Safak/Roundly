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
    private(set) var values = [UInt16]()

    var channels: Int { colors + (hasAlpha ? 1 : 0) }
    private var maximum: UInt16 { bits == 8 ? 255 : .max }

    init(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) throws {
        guard let space = image.colorSpace, space.model == .rgb || space.model == .monochrome else {
            throw Failure("This image is not RGB or grayscale. Export an RGB image first.")
        }
        let bits = image.bitsPerComponent
        guard (bits == 8 || bits == 16), !image.bitmapInfo.contains(.floatComponents),
              let data = image.dataProvider?.data else {
            throw Failure("Use an 8/16-bit RGB or grayscale source to preserve the samples in a PNG.")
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
        values.reserveCapacity(width * height * channels)
        try (data as Data).withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            func read(_ pixel: Int, _ component: Int) -> UInt16 {
                if bits == 8 {
                    return UInt16(bytes[pixel + (reversed ? 3 - component : component)])
                }
                let word = bytes.loadUnaligned(fromByteOffset: pixel + component * 2, as: UInt16.self)
                return littleEndian ? UInt16(littleEndian: word) : UInt16(bigEndian: word)
            }

            for y in 0..<height {
                let row = scan.start + y * scan.row
                for x in 0..<width {
                    let pixel = row + x * scan.column
                    let opacity = hasAlpha ? read(pixel, alphaIndex) : maxValue
                    for c in colorIndices {
                        let value = read(pixel, c)
                        values.append(premultiplied ? try unpremultiply(value, alpha: opacity) : value)
                    }
                    if hasAlpha { values.append(opacity) }
                }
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
        let alpha = hasAlpha ? Double(values[end]) / maxValue : 1
        // Black contributes positive opacity whenever the pixel is masked.
        let outAlpha = 1 - fraction * (1 - alpha)
        for i in start..<end {
            let result = Double(values[i]) * fraction * alpha / outAlpha
            values[i] = UInt16(result.rounded())
        }
        if hasAlpha { values[end] = UInt16((maxValue * outAlpha).rounded()) }
    }

    func makeImage() throws -> CGImage {
        let alpha: CGImageAlphaInfo = hasAlpha ? .last : .none
        var info = CGBitmapInfo(rawValue: alpha.rawValue)
        var data = Data(count: values.count * (bits / 8))
        if bits == 16 { info.insert(.byteOrder16Big) }
        data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            if bits == 8 {
                for i in values.indices { buffer[i] = UInt8(values[i]) }
            } else {
                let words = buffer.bindMemory(to: UInt16.self)
                for i in values.indices { words[i] = values[i].bigEndian }
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: width, height: height, bitsPerComponent: bits,
                bitsPerPixel: bits * channels, bytesPerRow: width * channels * (bits / 8),
                space: space, bitmapInfo: info, provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent
              ) else {
            throw Failure("Could not create the PNG image.")
        }
        return image
    }
}
