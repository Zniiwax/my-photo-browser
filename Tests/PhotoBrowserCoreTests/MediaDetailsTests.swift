import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

final class MediaDetailsTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testReadsEXIFAndGPS() async throws {
        let url = root.appendingPathComponent("shot.jpg")
        try TestSupport.writeImageWithEXIF(to: url)

        let details = await MediaMetadataReader.loadDetails(url: url, kind: .photo)

        // 文件与尺寸
        XCTAssertEqual(details.fileName, "shot.jpg")
        XCTAssertEqual(details.dimensionsText, "1200 × 800")
        XCTAssertEqual(details.aspectRatioText, "3:2")

        // 相机与镜头
        XCTAssertEqual(details.cameraModel, "ILCE-7M4")
        XCTAssertEqual(details.cameraText, "SONY ILCE-7M4")
        XCTAssertEqual(details.lensModel, "FE 35mm F1.8")
        XCTAssertEqual(details.focalText, "35 mm（等效 52 mm）")
        XCTAssertTrue(details.hasCameraInfo)

        // 曝光
        XCTAssertEqual(details.aperture, 4.0)
        XCTAssertEqual(details.apertureText, "f/4.0")
        XCTAssertEqual(details.exposureText, "1/250 s")
        XCTAssertEqual(details.iso, 200)
        XCTAssertEqual(details.isoText, "ISO 200")
        XCTAssertEqual(details.exposureBiasText, "-0.3 EV")
        XCTAssertEqual(details.meteringMode, "评价测光")

        // 拍摄时间
        XCTAssertNotNil(details.captureDate)

        // GPS
        XCTAssertTrue(details.hasGPS)
        XCTAssertEqual(details.latitude ?? 0, 39.1031, accuracy: 0.0001)
        XCTAssertEqual(details.longitude ?? 0, 117.2009, accuracy: 0.0001)
        XCTAssertEqual(details.altitudeText, "12.5 m")
        XCTAssertEqual(details.coordinatesText, "39.103100° N, 117.200900° E")

        // 顶部摘要应当串起关键信息
        let summary = try XCTUnwrap(details.summaryText)
        XCTAssertTrue(summary.contains("SONY ILCE-7M4"), summary)
        XCTAssertTrue(summary.contains("f/4.0"), summary)
        XCTAssertTrue(summary.contains("1/250 s"), summary)
        XCTAssertTrue(summary.contains("ISO 200"), summary)
    }

    func testMissingEXIFDoesNotCrash() async throws {
        let url = root.appendingPathComponent("plain.png")
        try TestSupport.writeImage(to: url, width: 400, height: 300)

        let details = await MediaMetadataReader.loadDetails(url: url, kind: .photo)
        XCTAssertEqual(details.dimensionsText, "400 × 300")
        XCTAssertFalse(details.hasCameraInfo)
        XCTAssertFalse(details.hasGPS)
        XCTAssertNil(details.summaryText)
        XCTAssertNil(details.apertureText)
        // 缺字段时格式化结果要么是 nil 要么是占位，不应崩溃
        XCTAssertEqual(details.fileSizeText, "—")
    }

    func testBrokenFileReturnsEmptyDetails() async throws {
        let url = root.appendingPathComponent("broken.arw")
        try Data("not-a-raw".utf8).write(to: url)

        let details = await MediaMetadataReader.loadDetails(url: url, kind: .raw, fileSize: 8)
        XCTAssertEqual(details.fileSizeText, "8 B")
        XCTAssertNil(details.dimensionsText)
        XCTAssertFalse(details.hasCameraInfo)
    }

    func testFormattingHelpers() {
        var details = MediaDetails(fileName: "a.jpg", kind: .photo, fileSize: 2_500_000)
        XCTAssertEqual(details.fileSizeText, "2.4 MB")

        details.pixelSize = CGSize(width: 4000, height: 3000)
        XCTAssertEqual(details.aspectRatioText, "4:3")

        details.pixelSize = CGSize(width: 6000, height: 4000)
        XCTAssertEqual(details.aspectRatioText, "3:2")

        details.exposureTime = 2
        XCTAssertEqual(details.exposureText, "2 s")
        details.exposureTime = 1.0 / 60
        XCTAssertEqual(details.exposureText, "1/60 s")

        details.aperture = 11
        XCTAssertEqual(details.apertureText, "f/11")

        var video = MediaDetails(fileName: "a.mov", kind: .video, fileSize: 100)
        video.duration = 83
        XCTAssertEqual(video.durationText, "01:23")
        video.frameRate = 29.97
        XCTAssertEqual(video.frameRateText, "29.97 fps")
    }

    /// 回归：相机 / iPhone 的 JPEG 内嵌小预览图，查看器不能被它带偏。
    func testViewerUsesFullImageNotEmbeddedPreview() async throws {
        let url = root.appendingPathComponent("embedded-thumb.jpg")
        try TestSupport.writeImageWithEmbeddedThumbnail(to: url, width: 1200, height: 900)

        // 先确认这个文件确实带内嵌缩略图，并且按老写法会拿到一张小图
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let ifAbsent: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        let embedded = CGImageSourceCreateThumbnailAtIndex(source, 0, ifAbsent as CFDictionary)
        if let embedded {
            XCTAssertLessThan(max(embedded.width, embedded.height), 1024,
                              "这张测试图应当带一张小于请求尺寸的内嵌缩略图")
        }

        // 查看器使用的加载路径必须返回整图（按 maxPixelSize 降采样）
        let loaded = await ImageLoader.loadImage(url: url, maxPixelSize: 1024)
        let image = try XCTUnwrap(loaded)
        XCTAssertEqual(max(image.width, image.height), 1024)
    }
}
