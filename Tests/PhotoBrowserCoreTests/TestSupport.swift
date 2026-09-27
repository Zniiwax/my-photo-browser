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
