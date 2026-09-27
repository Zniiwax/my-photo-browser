import Foundation
import CoreGraphics

/// 单张媒体的完整信息（查看器右侧信息栏用）。
///
/// 与扫描阶段只读的 `MediaMetadata`（尺寸 / 时长 / 拍摄时间）不同，
/// 这里是**按需**读取：只在打开查看器时读当前这一张，
/// 避免为了 1 万张照片的库去解析全部 EXIF。
public struct MediaDetails: Sendable, Equatable {

    // MARK: - 文件
    public var fileName: String
    public var kind: MediaKind
    public var fileSize: Int64
    public var fileDate: Date?
    public var pixelSize: CGSize?
    public var orientation: Int?

    // MARK: - 图像 EXIF
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    /// 焦距（毫米）
    public var focalLength: Double?
    /// 35mm 等效焦距
    public var focalLength35: Double?
    /// 光圈 f/N
    public var aperture: Double?
    /// 快门时间（秒）
    public var exposureTime: Double?
    public var iso: Int?
    /// 曝光补偿（EV）
    public var exposureBias: Double?
    public var meteringMode: String?
    public var flash: String?
    public var whiteBalance: String?
    public var colorSpace: String?
    public var software: String?

    // MARK: - 位置
    public var latitude: Double?
    public var longitude: Double?
    public var altitude: Double?

    // MARK: - 视频
    public var duration: Double?
    public var frameRate: Double?
    public var codec: String?
    public var audioChannels: Int?

    public init(fileName: String, kind: MediaKind, fileSize: Int64) {
        self.fileName = fileName
        self.kind = kind
        self.fileSize = fileSize
    }

    public var hasGPS: Bool { latitude != nil && longitude != nil }

    /// 是否有任何相机 / 曝光信息（用于判断"这张照片没有 EXIF"）。
    public var hasCameraInfo: Bool {
        cameraMake != nil || cameraModel != nil || lensModel != nil
            || aperture != nil || exposureTime != nil || iso != nil || focalLength != nil
    }

    // MARK: - 展示用格式化

    public var fileSizeText: String {
        guard fileSize > 0 else { return "—" }
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(fileSize)
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0
            ? "\(Int(value)) \(units[index])"
            : String(format: "%.1f %@", value, units[index])
    }

    public var dimensionsText: String? {
        guard let size = pixelSize, size.width > 1, size.height > 1 else { return nil }
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    public var aspectRatioText: String? {
        guard let size = pixelSize, size.height > 1 else { return nil }
        let ratio = size.width / size.height
        guard ratio.isFinite, ratio > 0 else { return nil }
        // 常见比例用 x:y 表示，其余保留两位小数
        let common: [(CGFloat, String)] = [
            (1, "1:1"), (4.0 / 3, "4:3"), (3.0 / 2, "3:2"), (16.0 / 9, "16:9"),
            (3.0 / 4, "3:4"), (2.0 / 3, "2:3"), (9.0 / 16, "9:16"), (5.0 / 4, "5:4"),
            (65.0 / 24, "65:24"), (2, "2:1"), (1.0 / 2, "1:2")
        ]
        for (value, label) in common where abs(ratio - value) < 0.012 {
            return label
        }
        return String(format: "%.2f:1", ratio)
    }

    public var cameraText: String? {
        let parts = [cameraMake, cameraModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = Array(NSOrderedSet(array: parts)) as? [String] ?? parts
        return joined.isEmpty ? nil : joined.joined(separator: " ")
    }

    public var apertureText: String? {
        guard let aperture, aperture > 0 else { return nil }
        return aperture < 10
            ? String(format: "f/%.1f", aperture)
            : String(format: "f/%.0f", aperture)
    }

    public var exposureText: String? {
        guard let exposureTime, exposureTime > 0 else { return nil }
        if exposureTime >= 1 {
            return exposureTime.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f s", exposureTime)
                : String(format: "%.1f s", exposureTime)
        }
        return "1/\(Int((1 / exposureTime).rounded())) s"
    }

    public var isoText: String? {
        guard let iso, iso > 0 else { return nil }
        return "ISO \(iso)"
    }

    public var focalText: String? {
        guard let focalLength, focalLength > 0 else { return nil }
        let base = String(format: "%.0f mm", focalLength)
        guard let focalLength35, focalLength35 > 0, abs(focalLength35 - focalLength) > 1 else {
            return base
        }
        return "\(base)（等效 \(Int(focalLength35)) mm）"
    }

    public var exposureBiasText: String? {
        guard let exposureBias, abs(exposureBias) > 0.01 else { return nil }
        return String(format: "%+.1f EV", exposureBias)
    }

    public var durationText: String? {
        guard kind.isVideo, let duration, duration.isFinite, duration >= 0 else { return nil }
        let total = Int(duration.rounded())
        let seconds = total % 60
        let minutes = (total / 60) % 60
        let hours = total / 3600
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    public var frameRateText: String? {
        guard let frameRate, frameRate > 0 else { return nil }
        return String(format: "%.2f fps", frameRate)
    }

    public var coordinatesText: String? {
        guard let latitude, let longitude else { return nil }
        let latRef = latitude >= 0 ? "N" : "S"
        let lonRef = longitude >= 0 ? "E" : "W"
        return String(format: "%.6f° %@, %.6f° %@",
                      abs(latitude), latRef, abs(longitude), lonRef)
    }

    public var altitudeText: String? {
        guard let altitude else { return nil }
        return String(format: "%.1f m", altitude)
    }

    /// 顶部那一行"曝光摘要"，例如：
    /// `SONY ILCE-7M4 · 35 mm · f/4 · 1/250 s · ISO 200`
    public var summaryText: String? {
        var parts: [String] = []
        if let cameraText { parts.append(cameraText) }
        if let lensModel, !lensModel.isEmpty { parts.append(lensModel) }
        if kind.isVideo {
            if let frameRateText { parts.append(frameRateText) }
            if let durationText { parts.append(durationText) }
        } else {
            if let focalText { parts.append(focalText) }
            if let apertureText { parts.append(apertureText) }
            if let exposureText { parts.append(exposureText) }
            if let isoText { parts.append(isoText) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
