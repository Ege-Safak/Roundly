import CoreGraphics
import Foundation
import XCTest
@testable import RoundlyCore

final class StoreTests: XCTestCase {
    func testPreviewFollowsExportCropAndAllOptions() throws {
        let display = try DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 30, safeAreaTop: 0
        )
        let frame = CGRect(x: 12, y: 8, width: 640, height: 360)
        // These bar edges account for the source's fractional crop and whole PNG rows.
        for (size, barEnd) in [(CGSize(width: 341, height: 405), (139 - 106.59375) * 640 / 341),
                               (CGSize(width: 447, height: 181), 31.0 * 360 / 181)] {
            for options in WallpaperOptions.combinations {
                let (imageRect, path) = display.previewLayout(for: size, in: frame, options: options)
                XCTAssertEqual(imageRect.midX, frame.midX, accuracy: 0.001)
                XCTAssertEqual(imageRect.midY, frame.midY, accuracy: 0.001)
                XCTAssertEqual(imageRect.width / imageRect.height, size.width / size.height, accuracy: 0.001)
                XCTAssertEqual(min(imageRect.width / frame.width, imageRect.height / frame.height), 1, accuracy: 0.001)
                let top = frame.minY + (options.hideMenuBar ? barEnd : 0)
                XCTAssertEqual(path.boundingBoxOfPath.minY, top, accuracy: 0.01)
                XCTAssertTrue(path.contains(CGPoint(x: frame.midX, y: top + 1)))
                XCTAssertFalse(path.contains(CGPoint(x: frame.midX, y: top - 1)))
                for x in [frame.minX + 1, frame.maxX - 1] {
                    XCTAssertEqual(path.contains(CGPoint(x: x, y: top + 1)), !options.roundTopCorners)
                    XCTAssertEqual(path.contains(CGPoint(x: x, y: frame.maxY - 1)), !options.roundBottomCorners)
                    XCTAssertTrue(path.contains(CGPoint(x: x, y: frame.midY)))
                }
            }
        }
    }

    func testExportStaysInChosenDirectoryAndNeverFallsBackToInputFolder() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "p3", withExtension: "png", subdirectory: "Fixtures"))
        let original = root.appendingPathComponent("input.png")
        try files.copyItem(at: fixture, to: original)
        let folder = root.appendingPathComponent("Exports", isDirectory: true)
        let processor = try WallpaperProcessor(display: DisplayGeometry(
            size: CGSize(width: 320, height: 180), scale: 1, topInset: 30, safeAreaTop: 0
        ))
        XCTAssertEqual(processor.run([original, original], directory: folder).map(\.isError), [false, false])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path).sorted(),
                       ["input-roundly-2.png", "input-roundly.png"])
        XCTAssertEqual(processor.run([original], directory: original).map(\.isError), [true])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).sorted(), ["Exports", "input.png"])
        XCTAssertEqual(try Data(contentsOf: fixture), try Data(contentsOf: original))
    }
}
