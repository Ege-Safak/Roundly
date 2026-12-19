import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

enum PNGEncoder {
    static func write(_ pixels: Pixels, to url: URL, metadata: [CFString: Any]) throws {
        let png = try autoreleasepool { try encode(pixels, metadata: metadata) }
        let scanBytes = (pixels.width * pixels.bytesPerPixel + 1) * pixels.height
        let output = compact(png, scanBytes: scanBytes) ?? png
        try output.write(to: url, options: .withoutOverwriting)
    }

    private static func encode(_ pixels: Pixels, metadata: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure("Could not create a PNG encoder.") }
        CGImageDestinationAddImage(destination, try pixels.makeImage(), metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure("PNG encoding failed.") }
        return Data(referencing: data)
    }

    // Only process our own ImageIO output. The consecutive IDAT chunks form one
    // zlib stream. Recompress the filtered rows, leaving all other chunks intact.
    static func compact(_ png: Data, scanBytes: Int) -> Data? {
        guard png.startIndex == 0, png.count <= Int(Int32.max),
              let count = UInt32(exactly: scanBytes), count > 0 else { return nil }
        let idat = Array("IDAT".utf8)
        var payload = [UInt8]()
        payload.reserveCapacity(png.count)
        var start: Int?
        var offset = 8
        while offset + 12 <= png.count {
            let length = png[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
            let end = offset + 12 + length
            guard end <= png.count else { return nil }
            if png[(offset + 4)..<(offset + 8)].elementsEqual(idat) {
                if start == nil { start = offset }
                payload.append(contentsOf: png[(offset + 8)..<(end - 4)])
            } else if start != nil {
                break
            }
            offset = end
        }
        guard let start, !payload.isEmpty, offset + 12 <= png.count,
              let length = recompress(&payload, scanBytes: count),
              Int(length) + 12 < offset - start else { return nil }

        let crc = UInt32(crc32(crc32(0, idat, 4), payload, length))
        var result = Data()
        result.reserveCapacity(png.count - (offset - start) + 12 + Int(length))
        result.append(png.prefix(start))
        withUnsafeBytes(of: length.bigEndian) { result.append(contentsOf: $0) }
        result.append(contentsOf: idat)
        result.append(contentsOf: payload.prefix(Int(length)))
        withUnsafeBytes(of: crc.bigEndian) { result.append(contentsOf: $0) }
        result.append(png.suffix(from: offset))
        return result
    }

    private static func recompress(_ payload: inout [UInt8], scanBytes count: UInt32) -> UInt32? {
        var rows = [UInt8](repeating: 0, count: Int(count))
        var size = uLong(count)
        guard uncompress(&rows, &size, payload, uLong(payload.count)) == Z_OK, size == count else { return nil }

        // Reuse the payload as a bounded output buffer. If it fills, keep ImageIO's PNG.
        var stream = z_stream()
        guard deflateInit2_(&stream, 4, Z_DEFLATED, 15, 8, Z_FILTERED,
                            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        let status = rows.withUnsafeMutableBufferPointer { input in
            payload.withUnsafeMutableBufferPointer { output in
                stream.next_in = input.baseAddress
                stream.avail_in = count
                stream.next_out = output.baseAddress
                stream.avail_out = UInt32(output.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        return status == Z_STREAM_END ? UInt32(stream.total_out) : nil
    }
}
