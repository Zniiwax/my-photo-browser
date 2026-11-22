import Foundation

/// 扩展名清单：照搬 camera-organizer 的 `media_types.py` 默认值。
///
/// 单独放一个类型，是为了让「哪些算照片」这件事只有一处定义；
/// 以后要加格式，只改这里。
public enum OrganizerMediaTypes {

    /// 索尼的压缩 RAW：其实是 HEIF 容器，但扩展名是 .HIF，单独归一类。
    public static let hifExtensions: Set<String> = ["hif"]

    /// 相机 RAW（不解析内容，只负责归类）。
    public static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2",
        "raf", "rw2", "orf", "pef", "srw", "3fr", "erf", "mrw", "rwl",
        "x3f", "iiq", "raw", "bay", "cs1", "dc2", "dcr", "kdc", "r3d", "sti"
    ]

    /// 照片扩展名 = 常见出片格式 + RAW + HIF。
    public static let photoExtensions: Set<String> = Set([
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "webp",
        "bmp", "tif", "tiff", "gif"
    ]).union(rawExtensions).union(hifExtensions)

    /// 视频扩展名（含运动相机 / 全景相机）。
    public static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "qt", "avi", "mkv", "mts", "m2ts", "m2t",
        "mod", "tod", "mpg", "mpeg", "mpe", "3gp", "3g2", "wmv", "asf",
        "flv", "webm", "vob", "mxf",
        // 运动相机 / 全景相机
        "insv", "insp", "lrv", "braw"
    ]

    /// 附属文件：AAE / XMP / THM / SRT。
    public static let sidecarExtensions: Set<String> = [
        "aae",   // iPhone 编辑记录
        "xmp",   // 编辑元数据
        "thm",   // GoPro / 相机缩略图
        "srt"    // 字幕 / 运动数据
    ]

    /// 小写、不带点的扩展名；没有扩展名时返回空串。
    static func normalizedExtension(of url: URL) -> String {
        url.pathExtension.lowercased()
    }
}

/// 按扩展名 / 文件名判定媒体类型。
public enum OrganizerClassifier {

    /// 文件属于哪一大类。
    ///
    /// 判定顺序和 Python 版一致：照片 → 视频 → 附属文件 → 其它；
    /// 没有扩展名一律算「其它」。
    public static func kind(for url: URL) -> OrganizerKind {
        let suffix = OrganizerMediaTypes.normalizedExtension(of: url)
        guard !suffix.isEmpty else { return .other }
        if OrganizerMediaTypes.photoExtensions.contains(suffix) { return .photo }
        if OrganizerMediaTypes.videoExtensions.contains(suffix) { return .video }
        if OrganizerMediaTypes.sidecarExtensions.contains(suffix) { return .sidecar }
        return .other
    }

    /// 一张照片属于哪一子类。
    ///
    /// 判定顺序（先看格式，再看证据）：
    ///
    /// 1. `.hif` → HIF（索尼的压缩 RAW）
    /// 2. RAW 扩展名 → RAW
    /// 3. 相机厂商是 Apple，或者文件名像 iPhone → iPhone
    /// 4. 都不是 → 普通照片
    ///
    /// - Parameter cameraMake: EXIF 里的 Make 字段；读不到就退回文件名判断
    ///   （iPhone 的 `IMG_0001.HEIC` 本身就很好认）。
    public static func photoVariant(for url: URL, cameraMake: String? = nil) -> OrganizerPhotoVariant {
        let suffix = OrganizerMediaTypes.normalizedExtension(of: url)
        if OrganizerMediaTypes.hifExtensions.contains(suffix) { return .hif }
        if OrganizerMediaTypes.rawExtensions.contains(suffix) { return .raw }
        if isAppleMake(cameraMake) || looksLikeIPhoneName(url) { return .iphone }
        return .other
    }

    /// EXIF 里的 Make 是不是 Apple。
    public static func isAppleMake(_ cameraMake: String?) -> Bool {
        guard let cameraMake else { return false }
        let cleaned = cameraMake.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        return cleaned.lowercased().hasPrefix("apple")
    }

    /// 文件名像不像 iPhone 拍出来的。
    ///
    /// 去掉重复文件后缀（`IMG_1234 (1)` → `IMG_1234`）之后，匹配
    /// `IMG_0001` / `IMG_E0001`（编辑过）/ `IMG_20230915_101112`（带日期）这几种 iPhone 命名。
    public static func looksLikeIPhoneName(_ url: URL) -> Bool {
        let stem = normalizedStem(of: url)
        guard let pattern = Self.iphonePattern else { return false }
        return pattern.firstMatch(
            in: stem,
            options: [],
            range: NSRange(stem.startIndex..., in: stem)
        ) != nil
    }

    /// 配对键：让实况照片的 .MOV、iPhone 的 .AAE 能找到它的主角。
    ///
    /// - 去掉重复文件后缀：`IMG_1234 (1).HEIC` → `IMG_1234`
    /// - 归一化编辑版：`IMG_E1234.HEIC` → `IMG_1234`
    public static func pairKey(for url: URL) -> String {
        let stem = normalizedStem(of: url)
        guard let pattern = Self.editedPattern,
              let match = pattern.firstMatch(
                in: stem,
                options: [],
                range: NSRange(stem.startIndex..., in: stem)
              ),
              let prefixRange = Range(match.range(at: 1), in: stem),
              let digitRange = Range(match.range(at: 2), in: stem) else {
            return stem.uppercased()
        }
        return "\(stem[prefixRange].uppercased())_\(stem[digitRange])"
    }

    /// 去掉扩展名和结尾的重复后缀（` (1)` / ` (12)` …）。
    static func normalizedStem(of url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let pattern = Self.duplicatePattern,
              let match = pattern.firstMatch(
                in: stem,
                options: [],
                range: NSRange(stem.startIndex..., in: stem)
              ) else {
            return stem.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        }
        guard let matchRange = Range(match.range, in: stem) else {
            return stem.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        }
        let truncated = String(stem[stem.startIndex..<matchRange.lowerBound])
        return truncated.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 结尾的 ` (数字)` 重复后缀。
    private static let duplicatePattern = try? NSRegularExpression(pattern: #"\s*\(\d+\)$"#)

    /// `IMG_E1234` 这类编辑版命名。
    private static let editedPattern = try? NSRegularExpression(pattern: #"(?i)^(IMG|VID|DSC)_E(\d+)$"#)

    /// iPhone 的文件名：`IMG_0001` / `IMG_E0001` / `IMG_20230915_101112`。
    private static let iphonePattern = try? NSRegularExpression(
        pattern: #"(?i)^IMG[_-](?:E\d{4}|\d{4}|\d{8}(?:[_-]\d{6})?)$"#
    )
}
