import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoBrowserCore

enum TestSupport {
    /// 生成一张临时图片文件（用于验证扫描 / 元数据 / 缩略图链路）。
    @discardableResult
    static func writeImage(
        to url: URL,
        width: Int,
        height: Int,
        type: UTType = .png,
        color: (CGFloat, CGFloat, CGFloat) = (0.4, 0.6, 0.9)
    ) throws -> URL {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw NSError(domain: "TestSupport", code: 1)
        }
        context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else {
            throw NSError(domain: "TestSupport", code: 2)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestSupport", code: 3)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "TestSupport", code: 4)
        }
        return url
    }

    /// 创建临时目录，返回 URL（由调用方负责清理，测试进程结束后系统会回收）。
    static func makeTempDirectory(name: String = UUID().uuidString) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserTests", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 生成一张带 EXIF 的 JPEG，用于验证元数据读取。
    @discardableResult
    static func writeImageWithEXIF(
        to url: URL,
        width: Int = 1200,
        height: Int = 800
    ) throws -> URL {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let image = context.makeImage() else {
            throw NSError(domain: "TestSupport", code: 10)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestSupport", code: 11)
        }

        let exif: [CFString: Any] = [
            kCGImagePropertyExifFNumber: 4.0,
            kCGImagePropertyExifExposureTime: 1.0 / 250,
            kCGImagePropertyExifISOSpeedRatings: [200],
            kCGImagePropertyExifFocalLength: 35.0,
            kCGImagePropertyExifFocalLenIn35mmFilm: 52,
            kCGImagePropertyExifLensModel: "FE 35mm F1.8",
            kCGImagePropertyExifDateTimeOriginal: "2026:06:11 17:56:53",
            kCGImagePropertyExifMeteringMode: 5,
            kCGImagePropertyExifExposureBiasValue: -0.3
        ]
        let tiff: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "SONY",
            kCGImagePropertyTIFFModel: "ILCE-7M4",
            kCGImagePropertyTIFFSoftware: "PhotoBrowserTest"
        ]
        let gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 39.1031,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 117.2009,
            kCGImagePropertyGPSLongitudeRef: "E",
            kCGImagePropertyGPSAltitude: 12.5,
            kCGImagePropertyGPSAltitudeRef: 0
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: tiff,
            kCGImagePropertyGPSDictionary: gps
        ]

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "TestSupport", code: 12)
        }
        return url
    }

    /// 生成一张**内嵌小预览图**的 JPEG，模拟相机 / iPhone 照片的结构。
    /// 这类文件如果误用 FromImageIfAbsent，会读到内嵌的小图（实测 120×160）。
    @discardableResult
    static func writeImageWithEmbeddedThumbnail(
        to url: URL,
        width: Int = 1200,
        height: Int = 900
    ) throws -> URL {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let image = context.makeImage() else {
            throw NSError(domain: "TestSupport", code: 20)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "TestSupport", code: 21)
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationEmbedThumbnail: true
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "TestSupport", code: 22)
        }
        return url
    }

    static func makeItem(
        name: String,
        kind: MediaKind = .photo,
        aspect: CGFloat? = nil
    ) -> MediaItem {
        let url = URL(fileURLWithPath: "/tmp/\(name)")
        let size: CGSize? = aspect.map { CGSize(width: 1000 * $0, height: 1000) }
        return MediaItem(url: url, kind: kind, fileSize: 1000, pixelSize: size)
    }
}
