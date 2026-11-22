import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoBrowserCore

/// HEIC 的 EXIF。
///
/// macOS 自带的 ImageIO 能解 HEIC，也能读出它的 EXIF —— 所以相框里的
/// 机型、光圈、快门、ISO 照样能填上，不需要额外的解析器。
/// 这个测试把那件事钉住：HEIC 的 EXIF 不许哪天悄悄读不出来了。
final class HeicMetadataTests: XCTestCase {

    /// 写一张带 EXIF 的 HEIC，再读回来 —— 机型、镜头、光圈、快门、ISO 都得在。
    func testHeicExifIsReadable() throws {
        let url = try writeHeic()
        defer { try? FileManager.default.removeItem(at: url) }

        let details = MediaMetadataReader.readImageDetails(url: url)
        XCTAssertEqual(details.cameraMake, "Apple")
        XCTAssertEqual(details.cameraModel, "iPhone 15 Pro")
        XCTAssertEqual(details.lensModel, "iPhone 15 Pro back triple camera 6.765mm f/1.78")
        XCTAssertEqual(details.aperture ?? 0, 1.8, accuracy: 0.001)
        XCTAssertEqual(details.exposureTime ?? 0, 1.0 / 358, accuracy: 0.0005)
        XCTAssertEqual(details.iso, 80)
        XCTAssertEqual(details.focalLength ?? 0, 6.765, accuracy: 0.001)
    }

    /// HEIC 要能解码（能出图），尺寸也要读得出来。
    func testHeicDecodesAndKeepsItsSize() throws {
        let url = try writeHeic()
        defer { try? FileManager.default.removeItem(at: url) }

        let details = MediaMetadataReader.readImageDetails(url: url)
        XCTAssertEqual(details.pixelSize?.width, 64)
        XCTAssertEqual(details.pixelSize?.height, 48)

        let image = try XCTUnwrap(LayoutImageLoader.load(url: url))
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 48)
    }

    /// HEIC 的拍摄时间也要读得到（相框和排序都靠它）。
    func testHeicCaptureDateIsReadable() throws {
        let url = try writeHeic()
        defer { try? FileManager.default.removeItem(at: url) }

        let details = MediaMetadataReader.readImageDetails(url: url)
        let date = try XCTUnwrap(details.captureDate)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 11)
        XCTAssertEqual(parts.day, 5)
    }

    // MARK: - 小工具

    /// 写一张带 EXIF 的 HEIC 到临时目录。
    private func writeHeic() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("heic-metadata-\(UUID().uuidString).heic")
        let context = CGContext(
            data: nil, width: 64, height: 48,
            bitsPerComponent: 8, bytesPerRow: 64 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor(red: 200, green: 120, blue: 60).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let image = try XCTUnwrap(context.makeImage())

        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifFNumber: 1.8,
                kCGImagePropertyExifExposureTime: 1.0 / 358,
                kCGImagePropertyExifISOSpeedRatings: [80],
                kCGImagePropertyExifLensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
                kCGImagePropertyExifFocalLength: 6.765,
                kCGImagePropertyExifDateTimeOriginal: "2026:11:05 12:00:00"
            ] as [CFString: Any],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Apple",
                kCGImagePropertyTIFFModel: "iPhone 15 Pro"
            ] as [CFString: Any]
        ]

        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination), "写 HEIC 失败")
        return url
    }
}
