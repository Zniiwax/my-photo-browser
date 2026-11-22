import Foundation

/// 「拍摄单元」：同一张照片的若干个文件。
///
/// ## 为什么需要这个概念
///
/// 摄影师的素材库里，**同一张照片常常有多个文件**：
///
/// - 同一目录：`DSC02800.ARW` + `DSC02800.JPG`
/// - 平级两个目录：`HIF/DSC02800.HIF` + `RAW/DSC02800.ARW`
///
/// 这些文件**不是重复**，是同一张的两种（或多种）格式 —— 该留哪个是「挑格式」的问题，
/// 不是「挑片」的问题。
///
/// 而「连拍去重」判重的依据是「拍摄时间相邻 + 画面几乎一样」，同组的这几种文件
/// **两个条件都满足**（时间完全相同、画面本来就是同一张）—— 于是每一组都会被
/// 误判成「重复」，每组里非 keeper 的那个被标成「淘汰」。
/// 实际后果就是：RAW 全被标成「淘汰」，而 HIF 全留着（keeper 按路径小选，`HIF` < `RAW`）。
///
/// 所以判重之前得先**把同一张照片折叠成一个单元**，单元之间再比。
///
/// ## 归组规则
///
/// 保守起见，只有**确实指向同一张**的才归一组：
///
/// 1. 同一目录 + 同一个文件名主体（`DSC02800.ARW` + `DSC02800.JPG`）；
/// 2. 平级的两个目录 + 同一个文件名主体 + 这两个目录被认作「同源目录」
///    （`CompanionIndex` 的判定：目录名成对，或目录里有同名文件）。
public struct ShotIndex: Sendable {

    /// 一个拍摄单元。
    public struct Shot: Sendable, Identifiable {
        /// 单元的稳定标识（组内最小的文件路径）。
        public let id: String
        /// 属于这一张的所有文件（按路径排序）。
        public let members: [MediaItem]

        public init(id: String, members: [MediaItem]) {
            self.id = id
            self.members = members
        }

        /// 单元里**有特征值**的那个文件 —— 比相似度时用它。
        ///
        /// 位图优先（解码快、特征准），其次 RAW。
        public func representative(with features: [String: [Float]]) -> MediaItem? {
            members.first { features[$0.id] != nil && $0.kind == .photo }
                ?? members.first { features[$0.id] != nil }
        }

        /// 单元里所有成员的评分里最高的那个。
        public func bestRating(_ ratings: [String: Int]) -> Int {
            members.map { ratings[$0.id] ?? 0 }.max() ?? 0
        }
    }

    /// 全部拍摄单元。
    public let shots: [Shot]

    /// 文件路径 → 单元 id。
    private let shotIDByPath: [String: String]

    /// 给一批素材建立拍摄单元。
    ///
    /// - Parameter items: 工作区里的素材（视频会被忽略）。
    public init(items: [MediaItem]) {
        var parent: [String: String] = [:]
        for item in items where !item.kind.isVideo {
            parent[item.id] = item.id
        }

        /// 查所在集合的根，同时做路径压缩。
        func find(_ id: String) -> String {
            var root = id
            while let next = parent[root], next != root {
                root = next
            }
            var current = id
            while let next = parent[current], next != root {
                parent[current] = root
                current = next
            }
            return root
        }

        /// 合并两个集合。根取路径小的那个 —— 结果与输入顺序无关。
        func union(_ a: String, _ b: String) {
            let rootA = find(a)
            let rootB = find(b)
            guard rootA != rootB else { return }
            if rootA < rootB { parent[rootB] = rootA } else { parent[rootA] = rootB }
        }

        let stills = items.filter { !$0.kind.isVideo }

        // 规则一：同目录 + 同名主体。
        var byDirectoryAndStem: [String: [String]] = [:]
        for item in stills {
            let key = CompanionIndex.directory(for: item) + "/" + CompanionIndex.stem(for: item)
            byDirectoryAndStem[key, default: []].append(item.id)
        }
        for ids in byDirectoryAndStem.values where ids.count > 1 {
            for id in ids.dropFirst() { union(ids[0], id) }
        }

        // 规则二：平级的同源目录 + 同名主体。
        //
        // 用 `CompanionIndex` 认「同源目录」—— 它已经处理了「目录名成对」
        // 和「目录里有同名文件」两种证据，比这里自己写一套更稳。
        let companionIndex = CompanionIndex(items: stills)
        for item in stills {
            for companion in companionIndex.companions(of: item) {
                union(item.id, companion.item.id)
            }
        }

        // 汇总。
        let itemByID = Dictionary(stills.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var membersByRoot: [String: [MediaItem]] = [:]
        for id in parent.keys {
            guard let item = itemByID[id] else { continue }
            membersByRoot[find(id), default: []].append(item)
        }

        var shotIDByPath: [String: String] = [:]
        let sorted = membersByRoot.keys.sorted().map { root -> Shot in
            let members = (membersByRoot[root] ?? []).sorted { $0.id < $1.id }
            for member in members { shotIDByPath[member.id] = root }
            return Shot(id: root, members: members)
        }
        self.shots = sorted
        self.shotIDByPath = shotIDByPath
    }

    /// 某个文件属于哪个拍摄单元。
    public func shotID(for item: MediaItem) -> String? {
        shotIDByPath[item.id]
    }

    /// 某个文件所属的拍摄单元。
    public func shot(for item: MediaItem) -> Shot? {
        guard let id = shotIDByPath[item.id] else { return nil }
        return shots.first { $0.id == id }
    }
}
