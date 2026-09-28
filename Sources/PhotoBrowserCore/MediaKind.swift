import Foundation

/// 媒体类型：普通照片 / RAW / 视频。
public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case photo
    case raw
    case video

    public var isVideo: Bool { self == .video }
    public var isStill: Bool { !isVideo }

    /// 用于 Hover / 查看器的短标签。
    public var badgeText: String {
        switch self {
        case .photo: return ""
        case .raw: return "RAW"
        case .video: return "视频"
        }
    }
}

/// 媒体数量统计。
public struct MediaCounts: Sendable, Equatable {
    public var photo: Int
    public var raw: Int
    public var video: Int

    public init(photo: Int = 0, raw: Int = 0, video: Int = 0) {
        self.photo = photo
        self.raw = raw
        self.video = video
    }

    /// 静态照片总数（含 RAW）。
    public var stillCount: Int { photo + raw }
    public var total: Int { photo + raw + video }

    public mutating func add(_ kind: MediaKind) {
        switch kind {
        case .photo: photo += 1
        case .raw: raw += 1
        case .video: video += 1
        }
    }

    /// 删除条目后回退计数（下限为 0，避免异常情况下出现负数）。
    public mutating func remove(_ kind: MediaKind) {
        switch kind {
        case .photo: photo = max(0, photo - 1)
        case .raw: raw = max(0, raw - 1)
        case .video: video = max(0, video - 1)
        }
    }

    /// 统计一组素材。
    public static func of(_ items: [MediaItem]) -> MediaCounts {
        var result = MediaCounts()
        for item in items { result.add(item.kind) }
        return result
    }

    /// `"451 张照片 · 12 个视频"` 这种给人看的说法（为零的那半不出现）。
    public var describingText: String {
        var parts: [String] = []
        if stillCount > 0 { parts.append("\(stillCount) 张照片") }
        if video > 0 { parts.append("\(video) 个视频") }
        return parts.isEmpty ? "空文件夹" : parts.joined(separator: " · ")
    }
}
