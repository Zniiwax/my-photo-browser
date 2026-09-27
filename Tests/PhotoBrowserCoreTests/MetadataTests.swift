import XCTest
import UniformTypeIdentifiers
import CoreGraphics
@testable import PhotoBrowserCore

final class MetadataTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testReadsPixelSizeForPNG() async throws {
        let url = root.appendingPathComponent("wide.png")
        try TestSupport.writeImage(to: url, width: 800, height: 400)

        let metadata = await MediaMetadataReader.read(url: url, kind: .photo)
        XCTAssertNotNil(metadata.pixelSize)
        XCTAssertEqual(metadata.pixelSize?.width, 800)
        XCTAssertEqual(metadata.pixelSize?.height, 400)
        XCTAssertTrue(metadata.isPlayable)
    }

    func testReadsPixelSizeForHEIC() async throws {
        let url = root.appendingPathComponent("shot.heic")
        try TestSupport.writeImage(to: url, width: 640, height: 480, type: .heic)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let metadata = await MediaMetadataReader.read(url: url, kind: .photo)
        XCTAssertEqual(metadata.pixelSize?.width, 640)
        XCTAssertEqual(metadata.pixelSize?.height, 480)
    }

    func testBrokenFileDoesNotCrash() async throws {
        let url = root.appendingPathComponent("broken.arw")
        try Data("definitely-not-a-raw".utf8).write(to: url)

        let metadata = await MediaMetadataReader.read(url: url, kind: .raw)
        XCTAssertNil(metadata.pixelSize)
        XCTAssertFalse(metadata.isPlayable)
    }

    func testBrokenVideoDoesNotCrash() async throws {
        let url = root.appendingPathComponent("broken.mov")
        try Data("definitely-not-a-video".utf8).write(to: url)

        let metadata = await MediaMetadataReader.read(url: url, kind: .video)
        XCTAssertNil(metadata.duration)
    }

    func testExifDateParsing() {
        XCTAssertNotNil(MediaMetadataReader.parseExifDate("2024:05:06 07:08:09"))
        XCTAssertNil(MediaMetadataReader.parseExifDate("not a date"))
    }

    func testImageLoaderProducesImage() async throws {
        let url = root.appendingPathComponent("load.png")
        try TestSupport.writeImage(to: url, width: 1200, height: 800)

        let image = await ImageLoader.loadImage(url: url, maxPixelSize: 512)
        XCTAssertNotNil(image)
        XCTAssertEqual(max(image?.width ?? 0, image?.height ?? 0), 512)
    }

    func testThumbnailProviderFallbackPath() async throws {
        let url = root.appendingPathComponent("thumb.png")
        try TestSupport.writeImage(to: url, width: 900, height: 600)

        // QuickLook 与 ImageIO 双通道：任一成功都算通过，重点是“不抛错、不崩溃”。
        let image = await ThumbnailProvider.shared.thumbnail(for: url, maxPixelSize: 256)
        XCTAssertNotNil(image)

        // 第二次应当命中缓存
        XCTAssertNotNil(ThumbnailProvider.shared.cachedThumbnail(for: url, maxPixelSize: 256))
    }

    func testThumbnailProviderHandlesUnreadableFile() async throws {
        let url = root.appendingPathComponent("missing.png")
        let image = await ThumbnailProvider.shared.thumbnail(for: url, maxPixelSize: 256)
        XCTAssertNil(image)
    }
}
