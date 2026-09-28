import Foundation

/// 工作区里的一个根文件夹。
///
/// 工作区是**一组**文件夹，不是「当前打开的那一个」—— 摄影师的照片本来就散在
/// 好几个地方（按年份、按项目、按待修/已修）。所有素材仍然是只读的：
/// 工作区只是记住「看哪几个文件夹」，不索引、不移动、不复制。
public struct WorkspaceRoot: Identifiable, Hashable, Sendable {
    public let url: URL

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    public init(url: URL) {
        // 统一路径写法：用户选文件夹时给的是 `/var/...`，而 Foundation 枚举目录时给的是
        // `/private/var/...`，不统一的话前缀对不上，素材会从树里、从侧栏数量里凭空消失。
        self.url = MediaPath.canonical(url.standardizedFileURL)
    }
}

/// 按根文件夹切分素材。纯函数，便于单测。
public enum WorkspaceFiltering {

    /// `path` 是不是 `folder` 本身、或它里面的东西。
    ///
    /// 一定要按目录边界比：`/A/B2` 不能算进 `/A/B`。
    public static func isUnder(_ path: String, _ folder: String) -> Bool {
        // 两边都规范化一遍：调用方可能拿着持久化里的旧写法、或用户刚选的路径来比。
        let path = MediaPath.canonical(path)
        let folder = MediaPath.canonical(folder)
        return path == folder || path.hasPrefix(folder + "/")
    }

    /// 一条路径属于哪个根。
    ///
    /// 用**最长前缀**匹配：允许把一个根套在另一个根里面（比如整块硬盘 + 其中一个项目文件夹），
    /// 那时里面的照片算在更具体的那个根下。
    public static func owner(of path: String, in roots: [WorkspaceRoot]) -> String? {
        var best: WorkspaceRoot?
        for root in roots {
            let base = root.url.path
            guard isUnder(path, base) else { continue }
            if best == nil || base.count > best!.url.path.count { best = root }
        }
        return best?.id
    }

    /// 挑出某个根下的素材。`rootID` 为 nil 表示「全部素材」。
    public static func items(
        _ items: [MediaItem],
        in rootID: String?,
        roots: [WorkspaceRoot]
    ) -> [MediaItem] {
        guard let rootID,
              let root = roots.first(where: { $0.id == rootID }) else { return items }
        return Self.items(items, under: root.url.path)
    }

    /// 挑出某个文件夹（可以是根，也可以是里面任何一层子目录）下的素材。
    /// `folder` 为 nil 表示「全部素材」。
    public static func items(_ items: [MediaItem], under folder: String?) -> [MediaItem] {
        guard let folder else { return items }
        return items.filter { isUnder($0.url.path, folder) }
    }

    /// 每个根各有多少素材（只算已经在 `items` 里的）。
    public static func counts(
        _ items: [MediaItem],
        roots: [WorkspaceRoot]
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in items {
            guard let id = owner(of: item.url.path, in: roots) else { continue }
            counts[id, default: 0] += 1
        }
        return counts
    }

    /// 去重：同一个文件被两个根都扫到时只留一份（先出现的那个）。
    public static func deduplicated(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    /// 从根一路到 `path` 的各级文件夹（含根、含 `path` 自己）。
    ///
    /// 选中某个深层子目录时，用它把上面的每一级都展开 —— 否则选中项藏在自己没展开的父级里。
    /// 路径不在任何根下面时返回空数组。
    public static func chain(to path: String, in roots: [WorkspaceRoot]) -> [String] {
        guard let root = roots
            .filter({ isUnder(path, $0.url.path) })
            .max(by: { $0.url.path.count < $1.url.path.count })
        else { return [] }

        let base = root.url.path
        var result = [base]
        guard path != base else { return result }

        var current = base
        for component in path.dropFirst(base.count + 1).split(separator: "/") {
            current += "/" + component
            result.append(current)
        }
        return result
    }
}
