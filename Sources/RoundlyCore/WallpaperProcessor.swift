import Foundation

public struct WallpaperProcessor: Sendable {
    let display: DisplayGeometry
    let options: WallpaperOptions

    public init(display: DisplayGeometry, options: WallpaperOptions = .init()) {
        self.display = display
        self.options = options
    }

    struct Output {
        let url: URL
        let usedFirstFrame: Bool
    }

    /// Work on one image at a time so large batches do not retain decoded images.
    func process(_ input: URL, directory: URL? = nil) throws -> Output {
        // Limit the lifetime of ImageIO's full-size buffers to one stage at a time.
        var frame = try autoreleasepool { try ImageSource(input).firstFrame() }
        let mask = WallpaperMask(width: frame.pixels.width, height: frame.pixels.height,
                                 display: display, options: options)
        mask.apply(to: &frame.pixels)

        let folder = directory ?? input.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temporary) }

        try autoreleasepool { try PNGEncoder.write(frame.pixels, to: temporary, metadata: frame.metadata) }
        try autoreleasepool { try verify(temporary, against: frame.pixels) }
        let stem = input.deletingPathExtension().lastPathComponent + "-roundly"
        let url = try moveToUnusedName(temporary, in: folder, stem: stem)
        return Output(url: url, usedFirstFrame: frame.hasMultipleFrames)
    }

    private func verify(_ url: URL, against expected: Pixels) throws {
        guard let decoded = try? ImageSource(url).pixels(),
              decoded.width == expected.width, decoded.height == expected.height,
              decoded.bits == expected.bits, decoded.colors == expected.colors,
              decoded.hasAlpha == expected.hasAlpha, decoded.bytes == expected.bytes else {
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
