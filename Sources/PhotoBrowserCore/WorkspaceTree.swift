import Foundation

/// 侧栏里的一个文件夹节点（根，或根下面的某一层子目录）。
public struct WorkspaceNode: Identifiable, Equatable, Sendable {
    public let url: URL
    /// 这个文件夹下面的素材数量，**含子目录**（点它就筛出这么多）。
    public let counts: MediaCounts
    /// 只算直接放在这个文件夹里的素材，不含子目录。
    public let directCounts: MediaCounts
    public let children: [WorkspaceNode]

    public var id: String { url.path }
    public var name: String { url.lastPathComponent }
    public var totalCount: Int { counts.total }
    public var hasChildren: Bool { !children.isEmpty }

    /// 自己和所有后代的路径。
    public var allPaths: [String] {
        [url.path] + children.flatMap(\.allPaths)
    }
}

/// 从扫出来的素材反推工作区的目录结构。
///
/// 结构与数量来自两个地方，各司其职：
/// - **有哪些文件夹**：扫描时走过哪些目录（`folders`），所以空文件夹也在树里；
/// - **各有多少素材**：`items`，和网格是同一批，不会出现「侧栏说 12 个、点开只有 9 个」。
public enum WorkspaceTree {

    /// 每个根一棵子树，顺序和 `roots` 一致。根自己总是出现（哪怕还没扫出东西），
    /// 免得刚加进工作区时根从侧栏上消失。
    ///
    /// - Parameter folders: 扫到的目录路径。不属于任何根的会被忽略。
    public static func build(
        folders: [String],
        items: [MediaItem],
        roots: [WorkspaceRoot]
    ) -> [WorkspaceNode] {
        var byRoot: [String: [MediaItem]] = [:]
        for item in items {
            guard let owner = WorkspaceFiltering.owner(of: item.url.path, in: roots) else { continue }
            byRoot[owner, default: []].append(item)
        }

        return roots.map { root in
            let builder = Builder(url: root.url)
            // 先摆结构（含空文件夹），再往里填数量。
            for folder in folders where WorkspaceFiltering.owner(of: folder, in: roots) == root.id {
                builder.ensureFolder(folder, base: root.url.path)
            }
            for item in byRoot[root.id] ?? [] {
                builder.insert(item, base: root.url.path)
            }
            return builder.node()
        }
    }

    /// 某个路径在树里存不存在（选中的文件夹可能被移走、或被清空了）。
    public static func contains(_ path: String, in nodes: [WorkspaceNode]) -> Bool {
        for node in nodes {
            if node.url.path == path { return true }
            if contains(path, in: node.children) { return true }
        }
        return false
    }

    // MARK: - 建树

    private final class Builder {
        let url: URL
        var counts = MediaCounts()
        var directCounts = MediaCounts()
        var children: [String: Builder] = [:]

        init(url: URL) {
            self.url = url
        }

        /// 把 `path` 这一层建出来（沿途缺的父目录一并补上）。
        func ensureFolder(_ path: String, base: String) {
            let path = MediaPath.canonical(path)
            let base = MediaPath.canonical(base)
            guard WorkspaceFiltering.isUnder(path, base) else { return }
            var current = self
            for component in path.dropFirst(base.count).split(separator: "/") {
                current = current.child(named: String(component))
            }
        }

        /// 把一个素材挂到它该在的那一层，沿途每一级都累加数量。
        func insert(_ item: MediaItem, base: String) {
            counts.add(item.kind)

            let path = item.url.path
            guard path.count > base.count + 1, path.hasPrefix(base + "/") else {
                // 直接躺在根目录里的文件（或路径异常）：算在根本身。
                directCounts.add(item.kind)
                return
            }

            let components = path.dropFirst(base.count + 1).split(separator: "/").dropLast()
            var current = self
            for component in components {
                current = current.child(named: String(component))
                current.counts.add(item.kind)
            }
            current.directCounts.add(item.kind)
        }

        private func child(named name: String) -> Builder {
            if let existing = children[name] { return existing }
            let created = Builder(url: url.appendingPathComponent(name, isDirectory: true))
            children[name] = created
            return created
        }

        func node() -> WorkspaceNode {
            WorkspaceNode(
                url: url,
                counts: counts,
                directCounts: directCounts,
                children: children.values
                    .sorted {
                        $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent)
                            == .orderedAscending
                    }
                    .map { $0.node() })
        }
    }
}
