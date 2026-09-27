import Foundation
import ImageIO
import AVFoundation
import CoreGraphics

/// 从文件中读出的元数据。
public struct MediaMetadata: Sendable {
    public var pixelSize: CGSize?
    public var duration: Double?
    public var captureDate: Date?
    public var isPlayable: Bool

    public init(pixelSize: CGSize? = nil, duration: Double? = nil, captureDate: Date? = nil, isPlayable: Bool = true) {
        self.pixelSize = pixelSize
        self.duration = duration
        self.captureDate = captureDate
        self.isPlayable = isPlayable
    }
}

/// 读取像素尺寸 / 时长 / 拍摄时间。
/// 全部使用 macOS 原生能力：ImageIO（含 RAW / HEIC）与 AVFoundation（视频）。
public enum MediaMetadataReader {

    public static func read(url: URL, kind: MediaKind) async -> MediaMetadata {
        switch kind {
        case .photo, .raw:
            return await readImage(url: url)
        case .video:
            return await readVideo(url: url)
        }
    }

    // MARK: - 静态图像（ImageIO，覆盖 JPEG / PNG / HEIC / 常见 RAW）

    public static func readImage(url: URL) async -> MediaMetadata {
        await Task.detached(priority: .utility) {
            readImageSync(url: url)
        }.value
    }

    public static func readImageSync(url: URL) -> MediaMetadata {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return MediaMetadata(pixelSize: nil, duration: nil, captureDate: nil, isPlayable: false)
        }

        var width = Self.double(from: properties[kCGImagePropertyPixelWidth])
        var height = Self.double(from: properties[kCGImagePropertyPixelHeight])
        let orientation = Self.int(from: properties[kCGImagePropertyOrientation]) ?? 1

        // 方向 5–8 表示需要旋转 90°，展示尺寸要交换宽高。
        if (5...8).contains(orientation), let w = width, let h = height {
            swap(&width, &height)
            _ = w; _ = h
        }

        var size: CGSize?
        if let width, let height, width > 1, height > 1 {
            size = CGSize(width: width, height: height)
        }

        var date: Date?
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            date = Self.parseExifDate(raw)
        }
        if date == nil,
           let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let raw = tiff[kCGImagePropertyTIFFDateTime] as? String {
            date = Self.parseExifDate(raw)
        }

        return MediaMetadata(
            pixelSize: size,
            duration: nil,
            captureDate: date,
            isPlayable: size != nil)
    }

    // MARK: - 视频（AVFoundation）

    public static func readVideo(url: URL) async -> MediaMetadata {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])

        var isPlayable = false
        if let value = try? await asset.load(.isPlayable) {
            isPlayable = value
        }

        var duration: Double?
        if let time = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(time)
            if seconds.isFinite, seconds > 0 { duration = seconds }
        }

        var size: CGSize?
        if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
            let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let transformed = naturalSize.applying(transform)
            let width = abs(transformed.width)
            let height = abs(transformed.height)
            if width > 1, height > 1 {
                size = CGSize(width: width, height: height)
            }
        }

        var date: Date?
        if let item = try? await asset.load(.creationDate),
           let value = try? await item.load(.dateValue) {
            date = value
        }

        return MediaMetadata(
            pixelSize: size,
            duration: duration,
            captureDate: date,
            isPlayable: isPlayable && duration != nil)
    }

    // MARK: - 工具

    static func parseExifDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let date = formatter.date(from: raw) { return date }
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: raw)
    }

    static func double(from value: Any?) -> CGFloat? {
        if let number = value as? NSNumber { return CGFloat(number.doubleValue) }
        if let value = value as? Double { return CGFloat(value) }
        if let value = value as? Int { return CGFloat(value) }
        return nil
    }

    static func int(from value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let value = value as? Int { return value }
        return nil
    }
}
