import Foundation
import UniformTypeIdentifiers

/// v1 支持的媒体格式（以 macOS 自身可解析能力为准）。
public enum SupportedFormats {

    /// 普通位图格式。
    public static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "hif",
        "tif", "tiff", "gif", "bmp", "jp2", "j2k", "webp", "avif"
    ]

    /// 常见 RAW 格式。是否可解码以 macOS ImageIO 能力为准，无法解码时按失败项处理。
    public static let rawExtensions: Set<String> = [
        "arw", "srf", "sr2", "cr2", "cr3", "crw", "nef", "nrw",
        "dng", "raf", "orf", "rw2", "raw", "rwl", "pef", "ptx",
        "srw", "3fr", "fff", "iiq", "cap", "eip", "erf", "kdc",
        "dcr", "mef", "mos", "mrw", "x3f", "r3d"
    ]

    /// 常见视频格式。播放能力由 AVFoundation 在打开时校验。
    public static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "mpg", "mpeg", "mts", "m2ts", "ts",
        "3gp", "3g2", "avi"
    ]

    public static var allExtensions: Set<String> {
        imageExtensions.union(rawExtensions).union(videoExtensions)
    }

    /// 根据扩展名判断媒体类型；不支持时返回 nil。
    public static func kind(for url: URL) -> MediaKind? {
        kind(forExtension: url.pathExtension)
    }

    public static func kind(forExtension ext: String) -> MediaKind? {
        let ext = ext.lowercased()
        guard !ext.isEmpty else { return nil }
        if rawExtensions.contains(ext) { return .raw }
        if imageExtensions.contains(ext) { return .photo }
        if videoExtensions.contains(ext) { return .video }
        return nil
    }

    public static func isSupported(_ url: URL) -> Bool {
        kind(for: url) != nil
    }

    /// 供 NSOpenPanel / 文档类型使用的 Content Type 列表。
    public static var contentTypes: [UTType] {
        var types: [UTType] = []
        for ext in allExtensions.sorted() {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }
}
