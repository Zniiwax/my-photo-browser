import Foundation

// MARK: - 枚举

/// 媒体大类：照片 / 视频 / 附属文件 / 其它。
///
/// 只按扩展名判定（照搬 camera-organizer 的 `media_types.py`）：
/// 快、可预期，也不怕文件损坏。
public enum OrganizerKind: String, Codable, Sendable, CaseIterable {
    case photo, video, sidecar, other

    /// 界面用的中文标签。
    public var label: String {
        switch self {
        case .photo: return "照片"
        case .video: return "视频"
        case .sidecar: return "附属文件"
        case .other: return "其他"
        }
    }
}

/// 照片再细分：按「哪来的 / 什么格式」分。
///
/// 混在一起导出时，一眼就能看出哪张是相机 RAW、哪张是索尼的 HIF、哪张是 iPhone 拍的。
public enum OrganizerPhotoVariant: String, Codable, Sendable, CaseIterable {
    case hif, raw, iphone, other

    /// 界面用的中文标签，同时也是归档时的子目录名默认值。
    public var label: String {
        switch self {
        case .hif: return "HIF"
        case .raw: return "RAW"
        case .iphone: return "iPhone"
        case .other: return "普通照片"
        }
    }
}

/// 日期来源。保留来源是为了让用户能核对「这个日期是怎么来的」。
public enum OrganizerDateSource: String, Codable, Sendable, CaseIterable {
    case exif, video, filename, fileTime

    /// 界面用的中文标签。
    public var label: String {
        switch self {
        case .exif: return "EXIF 拍摄时间"
        case .video: return "视频元数据"
        case .filename: return "文件名"
        case .fileTime: return "文件时间"
        }
    }
}

/// 日期目录的粒度。
public enum OrganizerLayout: String, Codable, Sendable, CaseIterable {
    case day, month, year, flat

    /// 界面用的中文标签。
    public var label: String {
        switch self {
        case .day: return "按天"
        case .month: return "按月"
        case .year: return "按年"
        case .flat: return "不分组"
        }
    }
}

/// 目标已存在时怎么办。
public enum OrganizerConflictPolicy: String, Codable, Sendable, CaseIterable {
    case rename, skip, overwrite

    /// 界面用的中文标签。
    public var label: String {
        switch self {
        case .rename: return "自动重命名"
        case .skip: return "跳过"
        case .overwrite: return "覆盖"
        }
    }
}

/// 搬运方式：移动还是复制。
public enum OrganizerMoveMode: String, Codable, Sendable, CaseIterable {
    case move, copy

    /// 界面用的中文标签。
    public var label: String {
        switch self {
        case .move: return "移动"
        case .copy: return "复制"
        }
    }
}

// MARK: - 选项

/// 归档规则。所有字段都能在界面上改。
public struct OrganizerOptions: Sendable, Equatable {
    /// 归档根目录。
    public var dest: URL
    /// 日期目录粒度。
    public var layout: OrganizerLayout
    /// 照片 / 视频分开建目录。
    public var split: Bool
    /// 照片再按 HIF / RAW / iPhone / 普通照片细分。
    public var splitPhotos: Bool
    /// 实况照片的 .MOV 跟着同名照片走。
    public var keepLivePairs: Bool
    /// 连非照片 / 视频的文件也一起归档。
    public var includeOthers: Bool
    /// 是否递归扫描子目录。
    public var recursive: Bool
    /// 目标已存在时的策略。
    public var onConflict: OrganizerConflictPolicy
    /// 目标已有同名同大小文件时视为「已归档」并跳过。
    public var skipSameFile: Bool
    /// 照片目录名。
    public var photoDir: String
    /// 视频目录名。
    public var videoDir: String
    /// 其它文件目录名。
    public var otherDir: String
    /// HIF 子目录名。
    public var hifDir: String
    /// RAW 子目录名。
    public var rawDir: String
    /// iPhone 子目录名。
    public var iphoneDir: String
    /// 普通照片子目录名。
    public var otherPhotoDir: String
    /// 整理日志目录名（相对归档根目录）。
    public var reportDir: String

    /// 默认值照搬 camera-organizer 的 `OrganizeOptions`。
    public init(
        dest: URL,
        layout: OrganizerLayout = .day,
        split: Bool = true,
        splitPhotos: Bool = true,
        keepLivePairs: Bool = false,
        includeOthers: Bool = false,
        recursive: Bool = true,
        onConflict: OrganizerConflictPolicy = .rename,
        skipSameFile: Bool = true,
        photoDir: String = "照片",
        videoDir: String = "视频",
        otherDir: String = "其他",
        hifDir: String = "HIF",
        rawDir: String = "RAW",
        iphoneDir: String = "iPhone",
        otherPhotoDir: String = "普通照片",
        reportDir: String = ".整理日志"
    ) {
        self.dest = dest
        self.layout = layout
        self.split = split
        self.splitPhotos = splitPhotos
        self.keepLivePairs = keepLivePairs
        self.includeOthers = includeOthers
        self.recursive = recursive
        self.onConflict = onConflict
        self.skipSameFile = skipSameFile
        self.photoDir = photoDir
        self.videoDir = videoDir
        self.otherDir = otherDir
        self.hifDir = hifDir
        self.rawDir = rawDir
        self.iphoneDir = iphoneDir
        self.otherPhotoDir = otherPhotoDir
        self.reportDir = reportDir
    }
}

// MARK: - 计划

/// 计划里单个文件的状态。
public enum OrganizerEntryStatus: String, Codable, Sendable {
    /// 会搬走。
    case planned
    /// 留在原地（附原因）。
    case skipped
}

/// 目标冲突的处理结果。
public enum OrganizerConflictKind: String, Codable, Sendable {
    /// 目标不存在，直接用。
    case new
    /// 目标已存在，自动改名避开。
    case renamed
    /// 目标已存在，覆盖。
    case overwrite
    /// 目标已存在，跳过。
    case skip
}

/// 归档计划里的单个文件。
public struct OrganizerPlanEntry: Sendable, Identifiable {
    /// 源文件路径。
    public let source: URL
    /// 媒体大类。
    public let kind: OrganizerKind
    /// 照片子类（非照片为 nil）。
    public let variant: OrganizerPhotoVariant?
    /// 解析出的拍摄 / 录制时间。
    public let date: Date
    /// 日期来源。
    public let dateSource: OrganizerDateSource
    /// 可读的日期时间字符串（如 `2023-09-15 10:11:12`）。
    public let dateDetail: String?
    /// 目标路径；被跳过时为 nil。
    public let target: URL?
    /// 处理状态。
    public let status: OrganizerEntryStatus
    /// 跳过原因。
    public let skipReason: String?
    /// 附加说明（如「与同名照片配对」）。
    public let note: String?
    /// 冲突处理结果。
    public let conflict: OrganizerConflictKind
    /// 文件大小（字节）。
    public let size: Int64

    /// 唯一标识用源路径：同一路径在一次计划里只出现一次。
    public var id: String { source.path }

    public init(
        source: URL,
        kind: OrganizerKind,
        variant: OrganizerPhotoVariant? = nil,
        date: Date,
        dateSource: OrganizerDateSource,
        dateDetail: String? = nil,
        target: URL? = nil,
        status: OrganizerEntryStatus = .planned,
        skipReason: String? = nil,
        note: String? = nil,
        conflict: OrganizerConflictKind = .new,
        size: Int64 = 0
    ) {
        self.source = source
        self.kind = kind
        self.variant = variant
        self.date = date
        self.dateSource = dateSource
        self.dateDetail = dateDetail
        self.target = target
        self.status = status
        self.skipReason = skipReason
        self.note = note
        self.conflict = conflict
        self.size = size
    }
}

/// 一份完整的归档计划。计划阶段只读磁盘，所以预览和真正执行是同一套逻辑。
public struct OrganizerPlan: Sendable {
    /// 会搬走的文件。
    public let entries: [OrganizerPlanEntry]
    /// 留在原地的文件。
    public let skipped: [OrganizerPlanEntry]
    /// 扫描过的来源（绝对路径）。
    public let sources: [URL]
    /// 归档根目录（绝对路径）。
    public let dest: URL
    /// 本次使用的规则（`dest` 已规范化为绝对路径）。
    public let options: OrganizerOptions
    /// 扫描过程中的错误。
    public let errors: [String]

    public init(
        entries: [OrganizerPlanEntry],
        skipped: [OrganizerPlanEntry],
        sources: [URL],
        dest: URL,
        options: OrganizerOptions,
        errors: [String] = []
    ) {
        self.entries = entries
        self.skipped = skipped
        self.sources = sources
        self.dest = dest
        self.options = options
        self.errors = errors
    }

    /// 计划搬走的总字节数。
    public var totalSize: Int64 {
        entries.reduce(0) { $0 + $1.size }
    }

    /// 按媒体大类统计条目数。
    public var countsByKind: [OrganizerKind: Int] {
        var counts: [OrganizerKind: Int] = [:]
        for entry in entries {
            counts[entry.kind, default: 0] += 1
        }
        return counts
    }

    /// 按照片子类统计条目数（只算照片）。
    public var countsByVariant: [OrganizerPhotoVariant: Int] {
        var counts: [OrganizerPhotoVariant: Int] = [:]
        for entry in entries {
            guard let variant = entry.variant else { continue }
            counts[variant, default: 0] += 1
        }
        return counts
    }

    /// 计划覆盖的日期范围（按天取整，与 Python 版一致）。
    public var dateSpan: ClosedRange<Date>? {
        guard !entries.isEmpty else { return nil }
        let calendar = OrganizerDateResolver.calendar
        let days = entries.map { calendar.startOfDay(for: $0.date) }
        guard let lower = days.min(), let upper = days.max() else { return nil }
        return lower...upper
    }
}
