import Foundation

/// RAW / JPEG 同名配对。
///
/// 摄影师常见的存法是同一张照片留一份 RAW 和一份 JPEG（iPhone 的 ProRAW 则是
/// HEIC + DNG），文件名相同、只差扩展名。删掉其中一张而留下另一张会剩个“半边”，
/// 所以默认把同名的一组一起删——但只在这组确实同时存在 RAW 和位图时才扩展，
/// 单独的 JPEG 不会被牵连。
public enum MediaPairing {

    /// 把一组 id 扩展成“包含同名 RAW / 位图兄弟文件”的集合。
    ///
    /// - Parameters:
    ///   - ids: 用户选中的条目 id（文件路径）。
    ///   - items: 当前库里的全部条目，用于查找兄弟文件。
    ///   - pairRawAndPhoto: 是否启用配对。关闭时原样返回。
    public static func expand(
        ids: Set<String>,
        in items: [MediaItem],
        pairRawAndPhoto: Bool
    ) -> Set<String> {
        guard pairRawAndPhoto, !ids.isEmpty else { return ids }

        var byID: [String: MediaItem] = [:]
        byID.reserveCapacity(items.count)
        var groups: [String: [MediaItem]] = [:]
        for item in items {
            byID[item.id] = item
            // 视频不参与配对。
            guard item.kind.isStill else { continue }
            groups[key(for: item), default: []].append(item)
        }

        var result = ids
        for id in ids {
            guard let item = byID[id], item.kind.isStill else { continue }
            let group = groups[key(for: item)] ?? []
            let hasRaw = group.contains { $0.kind == .raw }
            let hasPhoto = group.contains { $0.kind == .photo }
            guard hasRaw, hasPhoto else { continue }
            for sibling in group { result.insert(sibling.id) }
        }
        return result
    }

    /// 配对键：同目录 + 同名主体（去掉扩展名、忽略大小写）。
    static func key(for item: MediaItem) -> String {
        let directory = item.url.deletingLastPathComponent().path
        let base = item.url.deletingPathExtension().lastPathComponent.lowercased()
        return directory + "/" + base
    }
}
