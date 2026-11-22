import Foundation

/// 相机 RAW 的「同组文件」索引。
///
/// 摄影师的常见存法是同一张照片留两份：一份 RAW（`.ARW`）、一份压缩 RAW 或预览图
/// （索尼的 `.HIF`、机内直出的 `.JPG`）。两种存法：
///
/// - **同一目录**：`.ARW` 和 `.JPG` 并排放 —— 这由 `MediaPairing` 管（删一张就一起删）。
/// - **两个目录**：`HIF/` 和 `RAW/` 各一份 —— 目录不同，现有的配对认不出来。
///   这个索引就是补这一段：按**文件名主体**（`DSC02800`）跨目录配对。
///
/// 跨目录配对必须**保守**：只有当两个目录确实互为「同源目录」时才算一对 ——
/// 也就是它们的名字对得上（`HIF` ↔ `RAW`），而不是碰巧都有个叫 `IMG_0001` 的文件。
/// 认错了会误删，所以宁可漏配也不误配。
public struct CompanionIndex: Sendable {

    /// 一个同组文件。
    public struct Companion: Identifiable, Sendable {
        public let item: MediaItem
        /// 和主文件是什么关系。
        public let relation: Relation
        public var id: String { item.id }

        public enum Relation: String, Sendable {
            /// 另一份 RAW（比如 RAW 目录里的文件，对应 HIF 目录里的压缩 RAW）。
            case raw
            /// 压缩 RAW / 预览图（索尼的 `.HIF`）。
            case compressed
            /// 位图（机内直出的 JPEG）。
            case photo

            public var label: String {
                switch self {
                case .raw: return "RAW"
                case .compressed: return "压缩 RAW"
                case .photo: return "照片"
                }
            }
        }
    }

    /// 文件名主体（去掉扩展名）→ 同名的文件。
    private var byStem: [String: [MediaItem]] = [:]
    /// 目录 → 该目录里的文件名主体。
    private var stemsByDirectory: [String: Set<String>] = [:]
    /// 目录 → 互为同源的兄弟目录。
    private var companionDirectories: [String: Set<String>] = [:]
    /// 建好就算好：这个索引在素材没变的时候要反复用，别每次都重算。
    public private(set) var orphanRaws: [MediaItem] = []
    public private(set) var orphanCompressedRaws: [MediaItem] = []

    /// - Parameters:
    ///   - items: 工作区里的素材。
    ///   - directories: 工作区里**已知的目录**（含空目录）。
    ///     空目录也要给：用户把 `HIF/` 里那张删光之后，目录还在但一个文件都不剩，
    ///     光看素材是看不见它的 —— 不给的话，这一整个目录的 RAW 都会被漏掉。
    public init(items: [MediaItem], directories: [String] = []) {
        var byStem: [String: [MediaItem]] = [:]
        var stemsByDirectory: [String: Set<String>] = [:]
        for item in items {
            // 视频不参与配对。
            guard item.kind.isStill else { continue }
            let stem = Self.stem(for: item)
            byStem[stem, default: []].append(item)
            stemsByDirectory[Self.directory(for: item), default: []].insert(stem)
        }
        self.byStem = byStem
        self.stemsByDirectory = stemsByDirectory

        // 目录里装的「是什么类型的东西」——按名字配对时要靠它把关。
        var contents: [String: DirectoryContent] = [:]
        for (directory, stems) in stemsByDirectory {
            contents[directory] = Self.content(of: directory, stems: stems, itemsByStem: byStem)
        }

        // 候选目录 = 有素材的目录 + 已知目录（空目录也算）。
        var allDirectories = Set(stemsByDirectory.keys)
        for directory in directories where !directory.isEmpty {
            allDirectories.insert(MediaPath.canonical(directory))
        }

        // 互为同源的目录：同一个父目录，并且满足下面任意一条证据。
        var companionDirectories: [String: Set<String>] = [:]
        for directory in allDirectories {
            let parent = (directory as NSString).deletingLastPathComponent
            var partners: Set<String> = []
            for otherDirectory in allDirectories where otherDirectory != directory {
                guard (otherDirectory as NSString).deletingLastPathComponent == parent else { continue }
                guard Self.areCompanions(
                    directory,
                    otherDirectory,
                    stems: stemsByDirectory,
                    contents: contents) else { continue }
                partners.insert(otherDirectory)
            }
            companionDirectories[directory] = partners
        }
        self.companionDirectories = companionDirectories

        self.orphanRaws = Self.findOrphans(
            byStem: byStem, companionDirectories: companionDirectories, compressed: false)
        self.orphanCompressedRaws = Self.findOrphans(
            byStem: byStem, companionDirectories: companionDirectories, compressed: true)
    }

    /// 两个目录算不算「同一份素材的两半」。
    ///
    /// 证据一（最硬）：两个目录里有**同名的文件**。
    ///
    /// 证据二（兜底）：目录名本身像 RAW / 压缩 RAW 的一对（`RAW` 旁边是 `HIF`），
    /// **并且**目录内容也说得通（RAW 那边确实是 RAW，压缩那边确实是 .HIF 或空）。
    /// 这条是为了兜住「HIF 全被删光」的情况 —— 那时一个共同文件名都不剩，
    /// 光看文件名就认不出这两个目录本来是一对，孤儿 RAW 会全部漏掉。
    ///
    /// 为什么要卡内容：`RAW/` 旁边放一个 `JPG/` 的库很常见（导出的成片），
    /// 那时 RAW 原片是**有用**的，不能当成孤儿。只看名字会误伤，所以必须看内容。
    private static func areCompanions(
        _ left: String,
        _ right: String,
        stems: [String: Set<String>],
        contents: [String: DirectoryContent]
    ) -> Bool {
        let leftStems = stems[left] ?? []
        let rightStems = stems[right] ?? []
        if !leftStems.isDisjoint(with: rightStems) { return true }

        let leftRole = directoryRole(left)
        let rightRole = directoryRole(right)
        guard let leftRole, let rightRole, leftRole != rightRole else { return false }

        let leftContent = contents[left] ?? .empty
        let rightContent = contents[right] ?? .empty
        switch (leftRole, rightRole) {
        case (.rawSide, .compressedSide):
            return leftContent.allowsRawSide && rightContent.allowsCompressedSide
        case (.compressedSide, .rawSide):
            return leftContent.allowsCompressedSide && rightContent.allowsRawSide
        default:
            return false
        }
    }

    /// 目录里装的东西是什么类型。
    enum DirectoryContent {
        /// 只有 RAW。
        case rawOnly
        /// 只有压缩 RAW（`.HIF`）。
        case compressedOnly
        /// 混着别的东西。
        case mixed
        /// 一个素材都没有。
        case empty

        /// 这个目录能不能当成「RAW 那一半」。
        var allowsRawSide: Bool {
            switch self {
            case .rawOnly, .empty: return true
            case .compressedOnly, .mixed: return false
            }
        }

        /// 这个目录能不能当成「压缩 RAW 那一半」。
        var allowsCompressedSide: Bool {
            switch self {
            case .compressedOnly, .empty: return true
            case .rawOnly, .mixed: return false
            }
        }
    }

    /// 目录里装的东西是什么类型。
    private static func content(
        of directory: String,
        stems: Set<String>,
        itemsByStem: [String: [MediaItem]]
    ) -> DirectoryContent {
        guard !stems.isEmpty else { return .empty }
        var hasRaw = false
        var hasCompressed = false
        var hasOther = false
        for stem in stems {
            for item in itemsByStem[stem] ?? [] where Self.directory(for: item) == directory {
                if item.kind == .raw {
                    hasRaw = true
                } else if item.url.pathExtension.lowercased() == "hif" {
                    hasCompressed = true
                } else {
                    hasOther = true
                }
            }
        }
        if hasOther { return .mixed }
        if hasRaw && hasCompressed { return .mixed }
        if hasRaw { return .rawOnly }
        if hasCompressed { return .compressedOnly }
        return .empty
    }

    /// 某个文件在同一「来源目录」里的同组文件。
    public func companions(of item: MediaItem) -> [Companion] {
        guard item.kind.isStill else { return [] }
        let directory = Self.directory(for: item)
        guard let partners = companionDirectories[directory], !partners.isEmpty else { return [] }
        let stem = Self.stem(for: item)
        let candidates = byStem[stem] ?? []
        var result: [Companion] = []
        for candidate in candidates where candidate.id != item.id {
            guard Self.directory(for: candidate) != directory else { continue }
            guard partners.contains(Self.directory(for: candidate)) else { continue }
            guard let relation = Self.relation(of: candidate) else { continue }
            result.append(Companion(item: candidate, relation: relation))
        }
        return result.sorted { $0.item.fileName < $1.item.fileName }
    }

    /// 「孤儿 RAW」：RAW 还在，但同组的压缩 RAW / 照片已经被删了。
    ///
    /// 只在**确实存在同源目录**时才算 —— 只有 RAW、从来不存压缩 RAW 的素材库，
    /// 一个孤儿都找不到（不会把整库 RAW 都算成孤儿）。
    public func orphanRawsList() -> [MediaItem] { orphanRaws }

    /// 「孤儿压缩 RAW」：另一半已经没了。
    public func orphanCompressedRawsList() -> [MediaItem] { orphanCompressedRaws }

    private static func findOrphans(
        byStem: [String: [MediaItem]],
        companionDirectories: [String: Set<String>],
        compressed: Bool
    ) -> [MediaItem] {
        var result: [MediaItem] = []
        for items in byStem.values {
            for item in items {
                let isRaw = item.kind == .raw
                let ext = item.url.pathExtension.lowercased()
                let isCompressed = item.kind == .photo && ext == "hif"
                if compressed ? !isCompressed : !isRaw { continue }

                let directory = CompanionIndex.directory(for: item)
                guard let partners = companionDirectories[directory], !partners.isEmpty else { continue }
                // 同组的另一半还在，就不是孤儿。
                let hasPartner = items.contains { other in
                    other.id != item.id && partners.contains(CompanionIndex.directory(for: other))
                }
                if hasPartner { continue }
                result.append(item)
            }
        }
        return result.sorted { $0.fileName < $1.fileName }
    }

    // MARK: - 工具

    /// 文件名主体：去掉扩展名，忽略大小写。
    public static func stem(for item: MediaItem) -> String {
        item.url.deletingPathExtension().lastPathComponent.lowercased()
    }

    /// 所在目录。
    public static func directory(for item: MediaItem) -> String {
        item.url.deletingLastPathComponent().path
    }

    /// 目录名扮演的角色：RAW 那一半，还是压缩 RAW 那一半。
    enum DirectoryRole {
        case rawSide
        case compressedSide
    }

    /// 目录名的角色。认不出来就返回 nil（那就不参与「按名字配对」这条规则）。
    ///
    /// 摄影师的存法很固定：同一场拍摄放两个平级文件夹，一个放 RAW，一个放压缩 RAW。
    /// 认得出来这些名字，就能在「HIF 被删光、一个共同文件名都不剩」时仍然认出这俩是一对。
    static func directoryRole(_ directory: String) -> DirectoryRole? {
        let name = (directory as NSString).lastPathComponent.lowercased()
        if rawDirectoryTokens.contains(where: { name.contains($0) }) { return .rawSide }
        if compressedDirectoryTokens.contains(where: { name.contains($0) }) { return .compressedSide }
        return nil
    }

    /// 目录名里出现这些词，就算「RAW 那一半」。
    private static let rawDirectoryTokens = ["raw", "arw", "dng", "nef", "cr2", "cr3", "原始"]
    /// 目录名里出现这些词，就算「压缩 RAW 那一半」。
    ///
    /// 刻意**不含 jpg / jpeg**：很多库是 `RAW/`（原片）旁边放 `JPG/`（导出的成片），
    /// 那种情况下 RAW 原片是有用的，不能当成孤儿。只认「压缩 RAW」这种明确说法。
    private static let compressedDirectoryTokens = ["hif", "compressed", "压缩"]

    /// 这个文件算是哪一类同组件。
    static func relation(of item: MediaItem) -> Companion.Relation? {
        switch item.kind {
        case .raw:
            return .raw
        case .photo:
            let ext = item.url.pathExtension.lowercased()
            // 索尼的 `.HIF` 是压缩 RAW；`.HEIF` 是容器，不一定是 RAW。
            return ext == "hif" ? .compressed : .photo
        case .video:
            return nil
        }
    }
}
