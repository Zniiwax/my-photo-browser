import Foundation
import CoreGraphics

/// 一个媒体条目（照片 / RAW / 视频）。
/// 使用文件路径作为稳定 id，便于持久化“最后查看的照片”。
public struct MediaItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let kind: MediaKind
    public let fileName: String
    public let fileSize: Int64

    /// 像素尺寸（已按 EXIF 方向校正）。扫描阶段可能为 nil，元数据解析完成后补齐。
    public var pixelSize: CGSize?
    /// 视频时长（秒）。
    public var duration: Double?
    /// 拍摄时间（EXIF / 视频创建时间）。
    public var captureDate: Date?
    /// 文件系统时间，作为拍摄时间的兜底。
    public var fileDate: Date?
    /// 视频是否可播放（AVFoundation 校验结果）。
    public var isPlayable: Bool
    /// 元数据是否已经解析过（包括解析失败的情况）。
    public var metadataResolved: Bool

    public init(
        url: URL,
        kind: MediaKind,
        fileSize: Int64 = 0,
        pixelSize: CGSize? = nil,
        duration: Double? = nil,
        captureDate: Date? = nil,
        fileDate: Date? = nil,
        isPlayable: Bool = true,
        metadataResolved: Bool = false
    ) {
        // 统一路径写法：不然 `/private/var/...` 和 `/var/...` 会被当成两个文件，
        // 去重、按根归属、持久化的「上次看到哪」都会跟着错。
        let canonicalURL = MediaPath.canonical(url)
        self.id = canonicalURL.path
        self.url = canonicalURL
        self.kind = kind
        self.fileName = canonicalURL.lastPathComponent
        self.fileSize = fileSize
        self.pixelSize = pixelSize
        self.duration = duration
        self.captureDate = captureDate
        self.fileDate = fileDate
        self.isPlayable = isPlayable
        self.metadataResolved = metadataResolved
    }

    // MARK: - 布局相关

    /// 网格上那一行小字：`5960 × 3960 · 16.5 MB`。
    ///
    /// 分辨率要等后台补齐元数据才有；还没读到就只显示大小，别摆一个 `0 × 0`。
    /// 两者都没有（比如读不了的文件）返回 nil，那行就不出现。
    public var captionMetaText: String? {
        var parts: [String] = []
        if let pixelSize, pixelSize.width >= 1, pixelSize.height >= 1 {
            parts.append("\(Int(pixelSize.width.rounded())) × \(Int(pixelSize.height.rounded()))")
        }
        if fileSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 未知比例时使用的占位比例（横向 3:2）。
    public static let defaultAspect: CGFloat = 1.5
    /// 极端竖向内容的展示比例下限（对应高度上限约 2.5 倍列宽）。
    public static let minAspect: CGFloat = 0.4
    /// 极端全景的展示比例上限（对应高度上限约 1/3.2 列宽）。
    public static let maxAspect: CGFloat = 3.2

    /// 原始宽高比（未做展示裁剪）。
    public var rawAspectRatio: CGFloat {
        guard let size = pixelSize, size.width > 1, size.height > 1 else {
            return Self.defaultAspect
        }
        let ratio = size.width / size.height
        guard ratio.isFinite, ratio > 0 else { return Self.defaultAspect }
        return min(max(ratio, 0.02), 50)
    }

    /// 瀑布流高度计算用的比例（对极端全景 / 竖幅设置合理的展示上限）。
    public var layoutAspectRatio: CGFloat {
        min(max(rawAspectRatio, Self.minAspect), Self.maxAspect)
    }

    /// 排序用日期。
    public var sortDate: Date {
        captureDate ?? fileDate ?? .distantPast
    }

    /// 视频时长显示文案，如 "01:23"、"1:02:03"。
    public var durationText: String? {
        guard kind.isVideo, let duration, duration.isFinite, duration >= 0 else { return nil }
        let total = Int(duration.rounded())
        let seconds = total % 60
        let minutes = (total / 60) % 60
        let hours = total / 3600
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - Hashable（只以 id 判等，避免元数据刷新导致视图身份抖动）

    public static func == (lhs: MediaItem, rhs: MediaItem) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
