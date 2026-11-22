import Foundation

/// 某个目录的**当前**内容（只看这一层，不递归）。
///
/// 为什么需要它：磁盘上的文件随时会变（在 Finder 里删了、在 Lightroom 里导出了新的一批）。
/// App 内存里那份列表会过期，而**整库重扫太贵** —— 十万张照片的库重扫一次要几十秒，
/// 期间界面还得防抖重排。真正要做的只是「这一个目录变了没」，所以先做一份目录快照，
/// 再和内存里的条目对账（见 `DirectoryDelta`）。
public enum DirectorySnapshot {

    /// 列出这个目录直接放着哪些媒体文件（不递归）。
    ///
    /// 隐藏文件跳过（`.DS_Store` 之类）；符号链接跳过（可能构成环）；只收受支持的格式。
    public static func items(in directory: URL) -> [MediaItem] {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: MediaScanner.resourceKeys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [MediaItem] = []
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: Set(MediaScanner.resourceKeys))
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true { continue }
            guard let kind = SupportedFormats.kind(for: entry) else { continue }
            let size = Int64(values?.fileSize ?? values?.totalFileAllocatedSize ?? 0)
            // 时间字段的取法必须和 `MediaScanner` 一致，否则同一个文件在两次快照里
            // 会带着不同的 `fileDate`，被误判成「内容变了」。
            let fileDate = values?.creationDate ?? values?.contentModificationDate
            result.append(MediaItem(
                url: entry,
                kind: kind,
                fileSize: size,
                fileDate: fileDate))
        }
        return result
    }
}

/// 目录快照与内存中已有条目的**差量**。
///
/// 只有两种可能的变化会被认出来：
/// - **多了**：磁盘上有、内存里没有 → 新增；
/// - **没了**：内存里有、磁盘上已经不存在 → 删除。
///
/// 「内容变了但文件名没变」（比如照片被重新编辑过）不在这里处理 —— 那要读文件内容，
/// 成本高得多，而且照片墙上的缩略图本来就是按路径缓存的，App 里已经有单独的重扫入口。
public enum DirectoryDelta {

    /// 对账结果。
    public struct Result: Sendable {
        /// 磁盘上有、内存里没有的条目。
        public let added: [MediaItem]
        /// 内存里有、磁盘上已经没了的条目。
        public let removed: [MediaItem]
        /// 内容有变化（大小或修改时间不同）的条目。
        public let modified: [MediaItem]

        public var isEmpty: Bool {
            added.isEmpty && removed.isEmpty && modified.isEmpty
        }
    }

    /// 把「目录当前快照」和「内存里这个目录的条目」对账。
    ///
    /// - Parameters:
    ///   - snapshot: 磁盘上现在的内容（`DirectorySnapshot.items(in:)`）。
    ///   - existing: 内存里属于同一个目录的条目。
    public static func diff(snapshot: [MediaItem], existing: [MediaItem]) -> Result {
        let snapshotByID = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let existingByID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var added: [MediaItem] = []
        var modified: [MediaItem] = []
        for item in snapshot {
            guard let old = existingByID[item.id] else {
                added.append(item)
                continue
            }
            if old.fileSize != item.fileSize || old.fileDate != item.fileDate {
                modified.append(item)
            }
        }

        let removed = existing.filter { snapshotByID[$0.id] == nil }

        return Result(
            added: added.sorted { $0.url.path < $1.url.path },
            removed: removed.sorted { $0.url.path < $1.url.path },
            modified: modified.sorted { $0.url.path < $1.url.path })
    }
}
