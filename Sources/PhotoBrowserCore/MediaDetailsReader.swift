import Foundation
import ImageIO
import AVFoundation
import CoreGraphics

extension MediaMetadataReader {

    /// 按需读取单张媒体的完整信息（文件 / EXIF / GPS / 视频属性）。
    public static func loadDetails(
        url: URL,
        kind: MediaKind,
        fileSize: Int64 = 0,
        fileDate: Date? = nil
    ) async -> MediaDetails {
        var details = MediaDetails(
            fileName: url.lastPathComponent,
            kind: kind,
            fileSize: fileSize)
        details.fileDate = fileDate

        switch kind {
        case .photo, .raw:
            let image = await Task.detached(priority: .userInitiated) {
                readImageDetails(url: url)
            }.value
            merge(image, into: &details)
        case .video:
            let video = await readVideoDetails(url: url)
            merge(video, into: &details)
        }
        return details
    }

    /// 把读取结果合并进目标（nil 字段不覆盖）。
    private static func merge(_ source: MediaDetails, into target: inout MediaDetails) {
        if let value = source.pixelSize { target.pixelSize = value }
        if let value = source.orientation { target.orientation = value }
        if let value = source.captureDate { target.captureDate = value }
        if let value = source.cameraMake { target.cameraMake = value }
        if let value = source.cameraModel { target.cameraModel = value }
        if let value = source.lensModel { target.lensModel = value }
        if let value = source.focalLength { target.focalLength = value }
        if let value = source.focalLength35 { target.focalLength35 = value }
        if let value = source.aperture { target.aperture = value }
        if let value = source.exposureTime { target.exposureTime = value }
        if let value = source.iso { target.iso = value }
        if let value = source.exposureBias { target.exposureBias = value }
        if let value = source.meteringMode { target.meteringMode = value }
        if let value = source.flash { target.flash = value }
        if let value = source.whiteBalance { target.whiteBalance = value }
        if let value = source.colorSpace { target.colorSpace = value }
        if let value = source.software { target.software = value }
        if let value = source.latitude { target.latitude = value }
        if let value = source.longitude { target.longitude = value }
        if let value = source.altitude { target.altitude = value }
        if let value = source.duration { target.duration = value }
        if let value = source.frameRate { target.frameRate = value }
        if let value = source.codec { target.codec = value }
        if let value = source.audioChannels { target.audioChannels = value }
    }

    // MARK: - 图像（ImageIO：JPEG / PNG / HEIC / 常见 RAW）

    static func readImageDetails(url: URL) -> MediaDetails {
        var details = MediaDetails(fileName: url.lastPathComponent, kind: .photo, fileSize: 0)
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return details
        }

        var width = double(from: properties[kCGImagePropertyPixelWidth])
        var height = double(from: properties[kCGImagePropertyPixelHeight])
        details.orientation = int(from: properties[kCGImagePropertyOrientation])
        if let orientation = details.orientation, (5...8).contains(orientation) {
            swap(&width, &height)
        }
        if let width, let height, width > 1, height > 1 {
            details.pixelSize = CGSize(width: width, height: height)
        }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]

        details.cameraMake = string(from: tiff[kCGImagePropertyTIFFMake])
        details.cameraModel = string(from: tiff[kCGImagePropertyTIFFModel])
        details.software = string(from: tiff[kCGImagePropertyTIFFSoftware])
        details.lensModel = string(from: exif[kCGImagePropertyExifLensModel])
        details.focalLength = doubleValue(from: exif[kCGImagePropertyExifFocalLength])
        details.focalLength35 = doubleValue(from: exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        details.aperture = doubleValue(from: exif[kCGImagePropertyExifFNumber])
        details.exposureTime = doubleValue(from: exif[kCGImagePropertyExifExposureTime])
        details.exposureBias = doubleValue(from: exif[kCGImagePropertyExifExposureBiasValue])

        if let isoValues = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber] {
            details.iso = isoValues.first?.intValue
        } else {
            details.iso = int(from: exif[kCGImagePropertyExifISOSpeedRatings])
        }

        if let mode = int(from: exif[kCGImagePropertyExifMeteringMode]) {
            details.meteringMode = meteringModeName(mode)
        }
        if let flashValue = int(from: exif[kCGImagePropertyExifFlash]) {
            details.flash = flashValue & 1 == 1 ? "已闪光" : "未闪光"
        }
        if let wb = int(from: exif[kCGImagePropertyExifWhiteBalance]) {
            details.whiteBalance = wb == 0 ? "自动" : "手动"
        }
        if let cs = int(from: exif[kCGImagePropertyExifColorSpace]) {
            details.colorSpace = cs == 1 ? "sRGB" : (cs == 65535 ? "未校准" : "Adobe RGB")
        }

        if let raw = string(from: exif[kCGImagePropertyExifDateTimeOriginal]) {
            details.captureDate = parseExifDate(raw)
        }
        if details.captureDate == nil,
           let raw = string(from: tiff[kCGImagePropertyTIFFDateTime]) {
            details.captureDate = parseExifDate(raw)
        }

        if let latitude = doubleValue(from: gps[kCGImagePropertyGPSLatitude]),
           let longitude = doubleValue(from: gps[kCGImagePropertyGPSLongitude]) {
            let latRef = string(from: gps[kCGImagePropertyGPSLatitudeRef]) ?? "N"
            let lonRef = string(from: gps[kCGImagePropertyGPSLongitudeRef]) ?? "E"
            details.latitude = latRef.uppercased() == "S" ? -latitude : latitude
            details.longitude = lonRef.uppercased() == "W" ? -longitude : longitude
            if let altitude = doubleValue(from: gps[kCGImagePropertyGPSAltitude]) {
                let altRef = int(from: gps[kCGImagePropertyGPSAltitudeRef]) ?? 0
                details.altitude = altRef == 1 ? -altitude : altitude
            }
        }

        return details
    }

    // MARK: - 视频（AVFoundation）

    static func readVideoDetails(url: URL) async -> MediaDetails {
        var details = MediaDetails(fileName: url.lastPathComponent, kind: .video, fileSize: 0)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: false])

        if let time = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(time)
            if seconds.isFinite, seconds > 0 { details.duration = seconds }
        }

        if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
            let naturalSize = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let transformed = naturalSize.applying(transform)
            let width = abs(transformed.width)
            let height = abs(transformed.height)
            if width > 1, height > 1 {
                details.pixelSize = CGSize(width: width, height: height)
            }
            if let rate = try? await track.load(.nominalFrameRate), rate > 0 {
                details.frameRate = Double(rate)
            }
            if let formats = try? await track.load(.formatDescriptions), let format = formats.first {
                details.codec = fourCCString(CMFormatDescriptionGetMediaSubType(format))
            }
        }

        if let audioTracks = try? await asset.loadTracks(withMediaType: .audio), let audio = audioTracks.first {
            if let formats = try? await audio.load(.formatDescriptions), let format = formats.first,
               let description = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
                let channels = Int(description.pointee.mChannelsPerFrame)
                details.audioChannels = channels > 0 ? channels : nil
            }
        }

        if let item = try? await asset.load(.creationDate),
           let value = try? await item.load(.dateValue) {
            details.captureDate = value
        }

        return details
    }

    // MARK: - 工具

    static func string(from value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// EXIF 数值统一按 Double 读取（元数据字段用的是 Double，而非 CGFloat）。
    static func doubleValue(from value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? CGFloat { return Double(value) }
        return nil
    }

    static func meteringModeName(_ value: Int) -> String? {
        switch value {
        case 0: return "未知"
        case 1: return "平均测光"
        case 2: return "中央重点平均"
        case 3: return "点测光"
        case 4: return "多点测光"
        case 5: return "评价测光"
        case 6: return "局部测光"
        default: return nil
        }
    }

    /// 把 FourCC 编码转成可读字符串（如 `avc1`、`hvc1`）。
    static func fourCCString(_ code: FourCharCode) -> String? {
        guard code != 0 else { return nil }
        let bytes = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        guard bytes.allSatisfy({ $0 >= 32 && $0 < 127 }) else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }
}
