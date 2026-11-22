import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import PhotoBrowserCore

/// 一张照片这一轮分类的结果。
///
/// 「分类成功但一个标签都没过门槛」必须和「没跑成功」分开数：前者已经分析过了，
/// 不该再进队列；后者下次要重试。
private enum PhotoAnalysisOutcome: Sendable {
    case labeled
    case unlabeled
    case failed
}

/// 轻提示（错误 / 状态说明），自动消失。
struct Banner: Identifiable, Equatable {
    let id: UUID
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    init(text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.id = UUID()
        self.text = text
        self.actionTitle = actionTitle
        self.action = action
    }

    static func == (lhs: Banner, rhs: Banner) -> Bool { lhs.id == rhs.id }
}

/// 「清理孤儿 RAW」的确认内容。
///
/// 单独一个类型，是为了让界面只拿到「要删多少、占多大、举个例子」，
/// 而不用自己去碰 AppState 里的素材列表。
struct OrphanRawCleanupRequest: Identifiable, Equatable {
    let id = UUID()
    /// 要删几个文件。
    let count: Int
    /// 一共能腾出多少空间。
    let totalBytes: Int64
    /// 举几个例子，让用户知道自己要删的是什么样的文件。
    let samples: [String]
}

/// 全部 UI 状态的唯一持有者。
@MainActor
final class AppState: ObservableObject {

    static let shared = AppState()

    enum Phase: Equatable {
        case empty
        case scanning
        case gallery
        case emptyFolder
        case failed(String)
    }

    /// 排序依据与顺序都定义在 Core 里（可单测），这里只补界面文案。
    typealias SortMode = MediaSortKey

    // MARK: - 发布状态

    @Published private(set) var phase: Phase = .empty
    @Published private(set) var allItems: [MediaItem] = []
    @Published private(set) var displayItems: [MediaItem] = []
    /// 工作区里的根文件夹，顺序就是侧栏里的顺序。
    @Published private(set) var roots: [WorkspaceRoot] = []
    /// 侧栏里选中的那个文件夹 —— 可以是根，也可以是里面任何一层子目录；nil = 全部素材。
    @Published private(set) var selectedPath: String?
    /// 侧栏的目录树（结构来自扫过的目录，数量来自素材）。
    @Published private(set) var workspaceTree: [WorkspaceNode] = []
    /// 侧栏里展开了哪些文件夹。
    @Published private(set) var expandedPaths: Set<String> = []
    /// 工作区里全部素材的数量（照片 + 视频，**不受**「显示视频」开关影响）。
    @Published private(set) var counts = MediaCounts()
    /// 当前选中范围里的素材数量（同样不受「显示视频」影响），顶栏用它报数。
    @Published private(set) var scopeCounts = MediaCounts()
    @Published private(set) var issueCount = 0
    @Published private(set) var isScanning = false
    @Published private(set) var metadataResolvedCount = 0
    @Published private(set) var banner: Banner?
    @Published private(set) var viewerItemID: String?
    /// 瀑布流里通过 ⌘ 点击 / ⇧ 点击 / ⌘A 选中的条目。
    @Published private(set) var selectedIDs: Set<String> = []
    /// 选中项的先后顺序。排版要用它 —— 散落拼贴的第 1 张是底图、
    /// 三段式的第 1 张是大图，顺序本身就是入参的一部分。
    @Published private(set) var selectedOrder: [String] = []
    @Published var isDropTargeted = false
    @Published private(set) var recentFolderName: String?
    /// 上次的工作区里有几个文件夹（空状态里那句「继续上次」要用）。
    @Published private(set) var recentWorkspaceCount = 0
    @Published private(set) var recentFolderAvailable = false

    /// 当前选中的那个文件夹（没选就取第一个根）。
    ///
    /// 「在访达中显示这个文件夹」这类动作要用它；窗口标题也用它。
    var folderURL: URL? {
        if let selectedPath { return URL(fileURLWithPath: selectedPath) }
        return roots.first?.url
    }

    /// 当前筛选出来、真正进了网格的素材有多少。
    var displayCounts: MediaCounts { .of(displayItems) }

    /// 被「显示视频」开关挡住、没进网格的视频数。
    var hiddenVideoCount: Int { showVideos ? 0 : scopeCounts.video }

    /// 工作区里一共多少素材（侧栏「全部素材」那一行）。
    var workspaceItemCount: Int { counts.total }

    /// 检视器盯着的那张：优先是最后选中的（挑片时右栏就跟着换），
    /// 没有选中就是查看器里正在看的那张；都没有则不显示。
    var focusedItem: MediaItem? {
        let id = selectedOrder.last ?? selectionAnchorID ?? viewerItemID
        guard let id, let index = indexByID[id], allItems.indices.contains(index) else { return nil }
        return allItems[index]
    }

    /// 检视器里的完整信息（EXIF / 视频属性），按需读取 + 缓存。
    ///
    /// 和查看器一样只读「当前这一张」：为了右栏去解析整个库的 EXIF 是不划算的。
    @Published private(set) var inspectorDetails: MediaDetails?

    /// 当前网格有几列。↑↓ 按一行跳要它 —— 由照片墙在布局时写入。
    /// 故意不是 `@Published`：这只是给键盘用的读数，不该触发重绘。
    var gridColumnCount = 1

    // MARK: - 索引库（评分 / 旗标 / 标签）

    /// 本地索引库。**打不开也不影响浏览** —— 那时评分这些功能静默降级，
    /// 照片该怎么看还怎么看（索引是附加价值，不该成为单点故障）。
    private(set) var catalog: MediaCatalog?

    /// 网格里出现的那些格子的评分 / 旗标（只装**真正出现在屏幕上过**的，有上限）。
    @Published private(set) var visibleRecords: [String: PhotoRecord] = [:]

    /// 筛选条件（星级 / 旗标 / 标签），改完立刻重新筛。
    @Published var filter: CatalogFilter {
        didSet {
            guard filter != oldValue else { return }
            persistence.catalogMinimumRating = filter.minimumRating
            persistence.catalogFlag = filter.flag.map { $0 == .none ? "" : $0.rawValue } ?? ""
            persistence.catalogIncludeRejected = filter.includeRejected
            rebuildDisplay()
            pruneSelectionToDisplay()
        }
    }

    // MARK: - 搜索

    /// 搜索框里的词。中文走标签映射（日落 / 花 / 月亮），英文可直接写标签名，
    /// 顺带也会匹配文件名。
    @Published var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            rebuildDisplay()
            pruneSelectionToDisplay()
        }
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// ⌘F：把焦点送进搜索框。用一个自增值当信号，免得为了一个焦点把状态绑到 HeaderBar 外面。
    @Published private(set) var searchFocusRequest = 0

    func focusSearch() {
        searchFocusRequest += 1
    }

    /// 搜索命中的标签（给界面提示用：中文词映射到了哪些英文标签）。
    var searchLabels: [String] { SearchQuery.labels(for: searchText) }

    // MARK: - AI 分类（离线）

    /// 正在分析：`(已完成, 总数)`。nil = 没在跑。
    @Published private(set) var analysisProgress: (done: Int, total: Int)?

    private var analysisTask: Task<Void, Never>?

    var isAnalyzing: Bool { analysisProgress != nil }

    /// 把工作区里还没分析过的照片跑一遍分类。
    ///
    /// 为什么要「还没分析过的」：嵌入是每张一次性的成本，重扫时只处理新照片 ——
    /// 否则每次选文件夹都要把整个库重算一遍。
    /// - Parameter announce: 手动点菜单时 true（没活干会提示一句）；扫描结束自动触发时 false。
    func analyzeLibrary(announce: Bool = true) {
        guard let catalog, analysisTask == nil else { return }
        // 一次查询拿到「已经分析过」的集合，再求差集 —— 逐张查库在上万张时是上千次
        // SELECT；而且旧写法还受默认 20000 条上限截断，超大库里后面的照片会一直排不上队。
        //
        // 只处理静态照片：视频要先抽一帧才能分类（AVAssetImageGenerator），那是另一件事。
        let analyzed = catalog.pathsAnalyzed()
        let pending = allItems.filter { !$0.kind.isVideo && !analyzed.contains($0.id) }
        guard !pending.isEmpty else {
            if announce {
                showBanner("照片都分析过了，没有新的。（视频暂不参与内容分类）")
            }
            return
        }

        analysisProgress = (0, pending.count)
        DebugLog.log("开始分析 \(pending.count) 张")

        analysisTask = Task { [weak self] in
            var done = 0
            var labeled = 0
            var unlabeled = 0
            var failed = 0
            // 一次 4 张：分类是 CPU/GPU 活，串行跑浪费机器（10 万张会是 70 分钟 vs 20 分钟），
            // 但也不宜再高 —— 太高反而互相抢内存带宽，收益递减。
            let chunkSize = 4
            var start = 0

            while start < pending.count {
                if Task.isCancelled { break }
                let chunk = Array(pending[start..<min(start + chunkSize, pending.count)])

                // 分类 + 入库都在后台线程做完，主线程只拿回一个数字。
                let outcome = await withTaskGroup(
                    of: PhotoAnalysisOutcome.self
                ) { group -> (labeled: Int, unlabeled: Int, failed: Int) in
                    for item in chunk {
                        group.addTask(priority: .utility) {
                            guard let result = PhotoClassifier.classify(url: item.url) else {
                                return .failed
                            }
                            try? catalog.setLabels(
                                result.labels, feature: result.feature, for: item.id)
                            // 空标签也是「分析过了」：库里 model_id 写了，下次不会再排队。
                            return result.labels.isEmpty ? .unlabeled : .labeled
                        }
                    }
                    var counts = (labeled: 0, unlabeled: 0, failed: 0)
                    for await result in group {
                        switch result {
                        case .labeled: counts.labeled += 1
                        case .unlabeled: counts.unlabeled += 1
                        case .failed: counts.failed += 1
                        }
                    }
                    return counts
                }

                labeled += outcome.labeled
                unlabeled += outcome.unlabeled
                failed += outcome.failed
                done += chunk.count
                start += chunkSize
                self?.analysisProgress = (done, pending.count)
            }

            guard let self else { return }
            self.analysisTask = nil
            self.analysisProgress = nil
            // 分析刚写了一批标签：主题数字要重算（置脏，下一次重建显示时算）。
            self.themesNeedRefresh = true
            self.rebuildDisplay()
            let cancelled = Task.isCancelled
            DebugLog.log("分析结束：处理 \(done) 张，可搜索 \(labeled) 张，"
                + "没认出 \(unlabeled) 张，失败 \(failed) 张")
            self.showBanner(cancelled
                ? "已停止分析（分析了 \(done) 张）。"
                : self.analysisSummary(
                    labeled: labeled, unlabeled: unlabeled, failed: failed))
        }
    }

    /// 分析结束那句提示：**本次**做了什么，加上**累计**已分析多少张。
    ///
    /// 只说「N 张已可按内容搜索」会误导：分类成功但一个标签都没过门槛的那些，
    /// 也会被算进 N 里，用户搜不到就会怀疑根本没分析。
    private func analysisSummary(labeled: Int, unlabeled: Int, failed: Int) -> String {
        let analyzed = catalog?.pathsAnalyzed() ?? []
        let searchable = catalog?.pathsWithLabels() ?? []
        let stills = allItems.filter { !$0.kind.isVideo }
        let analyzedCount = stills.filter { analyzed.contains($0.id) }.count
        let searchableCount = stills.filter { searchable.contains($0.id) }.count

        let thisRun: String
        if labeled == 0, unlabeled > 0 {
            thisRun = "本次 \(unlabeled) 张都没认出内容"
        } else if unlabeled > 0 {
            thisRun = "本次 \(labeled) 张可搜索、\(unlabeled) 张没认出内容"
        } else {
            thisRun = "本次 \(labeled) 张可搜索"
        }

        var text = "分析完成：\(thisRun) · "
            + "已分析 \(analyzedCount)/\(stills.count) 张，\(searchableCount) 张可搜索"
        if failed > 0 {
            text += "（\(failed) 张读取失败，下次重试）"
        }
        return text
    }

    func cancelAnalysis() {
        analysisTask?.cancel()
    }

    // MARK: - 主题（按内容分类的浏览入口）

    /// 侧栏主题那一排数字。空 = 还没算过。
    @Published private(set) var themeCounts: [String: Int] = [:]
    /// 当前选中的主题。和文件夹是**两个维度**：文件夹是「在哪」，主题是「是什么」，可以叠加。
    @Published private(set) var selectedThemeID: String?

    /// 库内容变了就置脏，下一次重建显示时顺手重算主题数字。
    ///
    /// 为什么不直接在 `rebuildDisplay` 里算：那是 10 条 `COUNT`，
    /// 而扫描期间每读进一批都会触发一次重建 —— 挂在热路径上是白烧 CPU。
    private var themesNeedRefresh = false

    var selectedTheme: PhotoTheme? { PhotoThemeLibrary.theme(id: selectedThemeID) }

    /// 一条主题数据都没有（还没分析过 / 分析还没跑完第一批）。
    var hasNoThemeData: Bool {
        themeCounts.isEmpty || themeCounts.values.allSatisfy { $0 == 0 }
    }

    /// 主题区是不是展开的。nil = 用户没动过。
    ///
    /// **必须是 `@Published`**：这一格只写进 `persistence`（UserDefaults），
    /// 而 UserDefaults 不是 ObservableObject —— 只写它，SwiftUI 收不到通知，
    /// 表现就是「点了标题没反应」，等别的原因触发重绘时才突然变成新状态。
    @Published private(set) var themeSectionExpanded: Bool?

    /// 默认展开：折叠是用户主动做的事，不该由"数据算出来了没有"替他决定 ——
    /// 那样启动时收起、扫完分析完自己弹开，看着像界面在乱动。
    var isThemeSectionExpanded: Bool { themeSectionExpanded ?? true }

    func toggleThemeSection() {
        let next = !isThemeSectionExpanded
        themeSectionExpanded = next        // 触发重绘
        persistence.themesExpanded = next  // 重启后还在
    }

    /// 选中一个主题；再点同一个 = 取消。
    func selectTheme(_ id: String?) {
        selectedThemeID = (selectedThemeID == id) ? nil : id
        rebuildDisplay()
    }

    func clearTheme() {
        guard selectedThemeID != nil else { return }
        selectedThemeID = nil
        rebuildDisplay()
    }

    // MARK: - 找相似（以图搜图）

    /// 以哪一张为锚点在找相似。nil = 没在找。
    @Published private(set) var similarAnchor: MediaItem?
    /// 命中的路径（**含锚点自己** —— 它距离为 0，用户对照着看方便）。
    @Published private(set) var similarMatchIDs: Set<String> = []
    /// 这次实际比了多少张（库里有特征值的）。
    @Published private(set) var similarComparedCount = 0

    var isFindingSimilar: Bool { similarAnchor != nil }

    /// 结果里除锚点自己之外的张数。
    var similarOtherCount: Int { max(similarMatchIDs.count - 1, 0) }

    /// 取前多少张。
    ///
    /// 不设绝对距离阈值：距离的绝对值跨图不可比（细节丰富的照片和谁都"不太像"），
    /// 排序才稳。所以这里给的是"最像的 N 张"，界面上也照这个说。
    static let similarLimit = 40

    /// 以某一张为锚点找相似的。
    func findSimilar(to item: MediaItem) {
        guard let catalog else { return }
        let stills = allItems.filter { !$0.kind.isVideo }
        let anchorID = item.id

        Task { [weak self] in
            // 读特征值是 DB + 解码的活，放后台；一张 768 维 float16 只有 1.5KB，
            // 八百张也就 1MB 出头，一次全捞出来比来比去最快。
            let features = await Task.detached(priority: .userInitiated) {
                catalog.features(for: stills.map(\.id))
            }.value

            guard let anchor = features[anchorID] else {
                await MainActor.run {
                    self?.showBanner("这张还没有特征值 —— 先在「更多」里跑一遍内容分析（离线）。")
                }
                return
            }
            let hits = SimilaritySearch.nearest(to: anchor, among: features, limit: Self.similarLimit)

            await MainActor.run {
                guard let self else { return }
                self.similarAnchor = item
                self.similarMatchIDs = Set(hits.map(\.path))
                self.similarComparedCount = features.count
                self.rebuildDisplay()
            }
        }
    }

    func clearSimilar() {
        guard isFindingSimilar else { return }
        similarAnchor = nil
        similarMatchIDs = []
        similarComparedCount = 0
        rebuildDisplay()
    }

    /// 当前叠着的**筛选条件**（人能看懂的名字）。主题 / 找相似 / 评分 / 旗标。
    ///
    /// 文件夹范围不在这里 —— 它是「在哪」，和这些「是什么」的条件是两个维度。
    private var activeFilterTitles: [String] {
        var active: [String] = []
        if let theme = selectedTheme { active.append("主题「\(theme.title)」") }
        if let anchor = similarAnchor { active.append("与「\(anchor.fileName)」最像") }
        if filter.minimumRating > 0 { active.append("最低 \(filter.minimumRating) 星") }
        if filter.flag == .pick { active.append("只看保留") }
        if filter.flag == .reject { active.append("只看淘汰") }
        if !filter.includeRejected { active.append("隐藏淘汰") }
        return active
    }

    /// 顶栏那句筛选说明。报的是**筛完之后**的真实张数。
    ///
    /// 分开写成「主题 230 张 · 最像的 40 张」会出现自相矛盾的读数：
    /// 两个条件叠起来交集可能是 0，而屏幕上还写着 230 和 40。
    var filterSummaryText: String? {
        let active = activeFilterTitles
        guard !active.isEmpty else { return nil }
        let compared = isFindingSimilar ? "（比了 \(similarComparedCount) 张）" : ""
        return active.joined(separator: " ＋ ") + compared + "：\(displayItems.count) 张"
    }

    /// 网格空着、但**不是**「这里真没有素材」时，说清是被什么挡住的。
    /// 空状态页面靠它把话说对 —— 用户需要知道清哪个条件能救回来。
    var emptyReasonFromFilters: String? {
        let active = activeFilterTitles
        guard !active.isEmpty else { return nil }
        let scope = selectedPath.map { "「\(URL(fileURLWithPath: $0).lastPathComponent)」" } ?? "全部素材"
        return "\(scope)里，\(active.joined(separator: " ＋ ")) 叠在一起之后没有照片。"
    }

    /// 一键回到「什么都不筛」。
    ///
    /// 空的网格里那个按钮**必须真能把照片找回来**。只清文件夹范围是不够的：
    /// 路径本来就是 nil 时 `selectPath(nil)` 会早退，点了等于没点 ——
    /// 这正是「点回到全部素材没反应」的成因。主题、找相似、评分 / 旗标筛选都要一起清。
    func clearAllScoping() {
        selectedPath = nil
        selectedThemeID = nil
        similarAnchor = nil
        similarMatchIDs = []
        similarComparedCount = 0
        filter = .none
        persistWorkspace()
        rebuildDisplay()
        pruneSelectionToDisplay()
    }

    /// ESC 的统一出口：先退出「找相似」，再退出选中。
    func cancelCurrentContext() {
        if isFindingSimilar {
            clearSimilar()
        } else {
            clearSelection()
        }
    }

    // MARK: - 连拍去重

    /// 找一遍连拍重复：把每组里**非首选**的那几张标成「淘汰」。
    ///
    /// 为什么是打旗标而不是删文件：旗标可撤销、网格里一眼看得见、
    /// 「隐藏淘汰」这个开关立刻就能用上 —— 而删文件是不可逆的，
    /// 不该交给一个启发式算法代劳。挑"留哪张"的顺序也是确定的
    /// （评分 → 拍得最早），没有评分时**不假装能判断哪张更好**。
    func findBurstDuplicates() {
        guard let catalog else { return }
        let stills = allItems.filter { !$0.kind.isVideo }
        guard stills.count >= 2 else {
            showBanner("照片太少，没什么可比的。")
            return
        }
        let paths = stills.map(\.id)

        Task { [weak self] in
            // 特征值 + 星级都要读库，放后台算。
            let (features, ratings) = await Task.detached(priority: .userInitiated) {
                () -> ([String: [Float]], [String: Int]) in
                let features = catalog.features(for: paths)
                let records = catalog.records(for: paths)
                var ratings: [String: Int] = [:]
                for (path, record) in records where record.rating > 0 {
                    ratings[path] = record.rating
                }
                return (features, ratings)
            }.value

            let groups = BurstDetector.groups(
                among: stills, features: features, ratings: ratings)
            let marked = groups.flatMap(\.others).map(\.id)

            await MainActor.run {
                guard let self else { return }
                guard !features.isEmpty else {
                    self.showBanner("还没有特征值 —— 先在「更多」里跑一遍内容分析（离线）。")
                    return
                }
                guard !marked.isEmpty else {
                    self.showBanner("没找到连拍重复（比了 \(features.count) 张）。")
                    return
                }
                self.applyRecordChange(to: marked) { $0.flag = .reject }
                self.showBanner(
                    "找到 \(groups.count) 组连拍，把每组里非首选的 \(marked.count) 张标成了「淘汰」。"
                    + "按「评分 → 拍得最早」挑的；在「更多 → 只看淘汰」里复核，清旗标即可撤销。",
                    actionTitle: "只看这些",
                    duration: 10,
                    action: { [weak self] in self?.showOnlyRejected() })
            }
        }
    }

    /// 只看「淘汰」的那些 —— 复核连拍去重结果用。
    func showOnlyRejected() {
        filter = CatalogFilter(
            minimumRating: filter.minimumRating,
            flag: .reject,
            includeRejected: true)
    }

    /// 库里带「淘汰」标记的有几个。
    var rejectedCount: Int {
        visibleRecords.values.filter { $0.flag == .reject }.count
    }

    /// 清掉所有「淘汰」标记。
    ///
    /// 「连拍去重」认错的时候会一次标掉几百个 —— 逐张按「清除旗标」不现实，
    /// 所以给一个一键撤销。星级和标签不动，只清旗标。
    func clearAllRejectFlags() {
        guard let catalog else { return }
        let cleared: Int
        do {
            cleared = try catalog.clearRejectFlags()
        } catch {
            showBanner("清除失败：\(error.localizedDescription)")
            return
        }
        guard cleared > 0 else {
            showBanner("没有「淘汰」标记需要清除。")
            return
        }
        // 内存里那一份也得刷新，否则网格上的斜旗还在。
        for (id, record) in visibleRecords where record.flag == .reject {
            var updated = record
            updated.flag = .none
            visibleRecords[id] = updated
        }
        rebuildDisplay()
        pruneSelectionToDisplay()
        loadInspectorDetails()
        showBanner("已清除 \(cleared) 个「淘汰」标记。")
    }

    // MARK: - 索引库对账（改名 / 移动 / 删除）

    /// 扫描结束后把索引库和磁盘对一遍：
    ///
    /// 1. 给还没有指纹的老记录补上（一次性，之后只处理新增的）；
    /// 2. **认回**改过名 / 挪过窝的照片 —— 新路径库里没见过，但指纹能对上老记录，
    ///    就把那一条搬过去，评分 / 旗标 / 标签 / 特征值全部跟着走；
    /// 3. 清掉文件确实不在的记录（只清当前根目录底下的）。
    ///
    /// **顺序不能反**：先清的话，改名留下的那条老记录会在"认回"之前就被删掉。
    private func reconcileCatalog() {
        guard let catalog else { return }
        let items = allItems
        let rootPaths = roots.map(\.url.path)

        Task { [weak self] in
            let outcome = await Task.detached(priority: .utility) {
                () -> (adopted: Int, pruned: Int, seeded: Int) in
                var adopted = 0
                var seeded = 0

                // 1. 补指纹。第一次跑（老库一条都没有）会多花点时间，
                //    所以一轮最多补这么多，剩下的下一轮继续 —— 别让后台任务一口气吃几分钟 I/O。
                for path in catalog.pathsMissingFingerprint(limit: 5000) {
                    guard let fingerprint = MediaFingerprint.compute(for: URL(fileURLWithPath: path))
                    else { continue }
                    try? catalog.storeFingerprint(fingerprint, for: path)
                    seeded += 1
                }

                // 2. 认回。只看"扫描到但库里没有"的那些，所以重扫一万张老照片几乎零成本。
                let known = catalog.allPaths()
                for item in items where !known.contains(item.id) {
                    guard let fingerprint = MediaFingerprint.compute(for: item.url) else { continue }
                    if (try? catalog.adopt(path: item.id, fingerprint: fingerprint)) == true {
                        adopted += 1
                    }
                }

                // 3. 清孤儿（放在最后，别把还没认回的老记录先删了）。
                let pruned = catalog.pruneMissingPaths(under: rootPaths)
                return (adopted, pruned, seeded)
            }.value

            await MainActor.run {
                guard let self else { return }
                if outcome.adopted > 0 {
                    self.showBanner("有 \(outcome.adopted) 张照片改了名或换了位置 —— 评分和标签已经跟过去了。")
                }
                if outcome.seeded > 0 || outcome.adopted > 0 || outcome.pruned > 0 {
                    DebugLog.log("索引对账：补指纹 \(outcome.seeded) 条，认回 \(outcome.adopted) 条，清理 \(outcome.pruned) 条")
                }
            }
        }
    }

    func refreshThemeCounts() {
        guard let catalog else {
            themeCounts = [:]
            return
        }
        var counts: [String: Int] = [:]
        for theme in PhotoThemeLibrary.all {
            counts[theme.id] = catalog.count(matchingLabels: theme.labels)
        }
        themeCounts = counts
    }

    /// 某一张的评分（没记录就是 0）。
    func rating(for itemID: String) -> Int { visibleRecords[itemID]?.rating ?? 0 }

    func flag(for itemID: String) -> PhotoFlag { visibleRecords[itemID]?.flag ?? .none }

    /// 给选中的这些打分 / 打旗标（挑片时手不离键盘的那条路）。
    func setRating(_ value: Int) {
        applyRecordChange(to: selectedItemIDs) { $0.rating = min(max(value, 0), 5) }
    }

    /// 给指定的几张打分（查看器里点星星用）。
    ///
    /// 跟上面那条分开：查看器里看的是一张，点一下星星只该改这一张，
    /// 不能顺手把网格里多选的那批也改了。
    func setRating(_ value: Int, for itemIDs: [String]) {
        applyRecordChange(to: itemIDs) { $0.rating = min(max(value, 0), 5) }
    }

    func setFlag(_ value: PhotoFlag) {
        applyRecordChange(to: selectedItemIDs) { $0.flag = value }
    }

    /// 选中的条目（按选中顺序，没有顺序时按集合）。
    var selectedItemIDs: [String] {
        selectedOrder.isEmpty ? selectedIDs.sorted() : selectedOrder
    }

    /// 从检视器打分 / 打旗标前调用：确保「正在看的那张」在选中集合里，
    /// 否则打分的对象是空的。已经在多选里就保持多选（一次给一批打分）。
    func selectOnlyForRating(_ itemID: String) {
        guard !selectedIDs.contains(itemID) else { return }
        selectOnly(itemID)
    }

    private func applyRecordChange(to itemIDs: [String], _ change: (inout PhotoRecord) -> Void) {
        guard let catalog, !itemIDs.isEmpty else { return }
        try? catalog.update(paths: itemIDs, change)
        // 立刻更新内存里那一份，格子上的星标马上跟着变。
        cacheRecords(catalog.records(for: itemIDs), queried: itemIDs)
        // 记录变了，网格和筛选结果都可能跟着变（比如按「≥3 星」筛着，改成了 2 星就该消失）。
        rebuildDisplay()
        pruneSelectionToDisplay()
        // 检视器里那一份也刷新，否则右栏还显示旧星级。
        loadInspectorDetails()
    }

    /// 某个格子出现在屏幕上：需要它的评分 / 旗标就去取。
    ///
    /// 为什么按需取：以前是一次性把**整个显示列表**的记录读进来 —— 5 万张就是 5 万条常驻，
    /// 而且每次重建（扫描期间每批一次）都要重查一遍。现在只有真正滚到的那些才会被读，
    /// 而且是攒 40ms 批量查一次（一格一查更糟）。
    func requestRecord(for itemID: String) {
        guard catalog != nil, visibleRecords[itemID] == nil else { return }
        pendingRecordIDs.insert(itemID)
        scheduleRecordLoad()
    }

    private func scheduleRecordLoad() {
        recordLoadTask?.cancel()
        recordLoadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard let self, !Task.isCancelled, let catalog = self.catalog else { return }
            let ids = Array(self.pendingRecordIDs)
            self.pendingRecordIDs.removeAll()
            guard !ids.isEmpty else { return }
            self.cacheRecords(catalog.records(for: ids), queried: ids)
        }
    }

    /// 把查回来的记录放进缓存（没有记录的从缓存里去掉），并按上限淘汰最旧的。
    private func cacheRecords(_ records: [String: PhotoRecord], queried ids: [String]) {
        for id in ids {
            if let record = records[id] {
                if visibleRecords[id] == nil { recordOrder.append(id) }
                visibleRecords[id] = record
            } else {
                visibleRecords.removeValue(forKey: id)
            }
        }
        guard visibleRecords.count > Self.recordCacheLimit else { return }
        var excess = visibleRecords.count - Self.recordCacheLimit
        while excess > 0, !recordOrder.isEmpty {
            let id = recordOrder.removeFirst()
            if visibleRecords.removeValue(forKey: id) != nil { excess -= 1 }
        }
    }

    func loadInspectorDetails() {
        guard let item = focusedItem else {
            inspectorTask?.cancel()
            inspectorDetails = nil
            return
        }
        if let cached = inspectorDetailsCache[item.id] {
            inspectorDetails = cached
            return
        }
        inspectorDetails = nil
        inspectorTask?.cancel()
        inspectorTask = Task { [weak self] in
            let loaded = await MediaMetadataReader.loadDetails(
                url: item.url,
                kind: item.kind,
                fileSize: item.fileSize,
                fileDate: item.fileDate)
            guard let self, !Task.isCancelled else { return }
            // 和查看器一样设个上限：不加的话，挑片时一张张点过去，
            // 每张的 EXIF 都留着，几十万张就是白占几十 MB。
            if self.inspectorDetailsCache.count >= Self.inspectorCacheLimit {
                self.inspectorDetailsCache.removeAll()
            }
            self.inspectorDetailsCache[item.id] = loaded
            // 连着按方向键时会连开好几个读取：只有还停在同一张上才写进 UI，
            // 否则慢的那个回来会把已经换过去的内容盖掉。
            if self.focusedItem?.id == item.id {
                self.inspectorDetails = loaded
            }
        }
    }

    /// 左侧工作区栏是否显示。窄窗口下可以收起来。
    @Published var showSidebar: Bool {
        didSet {
            guard showSidebar != oldValue else { return }
            persistence.showWorkspaceSidebar = showSidebar
        }
    }

    /// 右侧检视器是否显示。
    @Published var showInspector: Bool {
        didSet {
            guard showInspector != oldValue else { return }
            persistence.showInspector = showInspector
        }
    }

    @Published var showVideos: Bool {
        didSet {
            guard showVideos != oldValue else { return }
            persistence.showVideos = showVideos
            rebuildDisplay()
        }
    }

    /// 全局外观。改完立刻作用到 `NSApp.appearance`，所有窗口一起变。
    @Published var appearance: AppearanceMode {
        didSet {
            guard appearance != oldValue else { return }
            persistence.appearanceMode = appearance.rawValue
            appearance.apply()
        }
    }

    @Published var sortMode: SortMode {
        didSet {
            guard sortMode != oldValue else { return }
            persistence.sortMode = sortMode.rawValue
            rebuildDisplay()
        }
    }

    /// 升序 / 降序。对「文件名」和「拍摄时间」都生效。
    @Published var sortOrder: MediaSortOrder {
        didSet {
            guard sortOrder != oldValue else { return }
            persistence.sortOrder = sortOrder.rawValue
            rebuildDisplay()
        }
    }

    /// 瀑布流显示密度（紧凑 / 标准 / 大图）。
    @Published var density: MasonryDensity {
        didSet {
            guard density != oldValue else { return }
            persistence.galleryDensity = density.rawValue
        }
    }

    /// 删除照片时是否连同同名的 RAW / JPEG 兄弟文件一起删（默认开启）。
    @Published var deletePairedRawJPEG: Bool {
        didSet {
            guard deletePairedRawJPEG != oldValue else { return }
            persistence.deletePairedRawJPEG = deletePairedRawJPEG
        }
    }

    // MARK: - 内部

    /// 一批删除的撤销信息。
    private struct TrashUndo {
        let entries: [(index: Int, item: MediaItem)]
        let results: [TrashResult]
    }

    let persistence: AppPersistence
    private let trashService = TrashService.default
    private var scanTask: Task<Void, Never>?
    private var metadataTasks: [Task<Void, Never>] = []
    private var bannerTask: Task<Void, Never>?
    private var persistenceTask: Task<Void, Never>?
    private var indexByID: [String: Int] = [:]
    private var scanGeneration = 0
    private var pendingTopItemID: String?
    private var pendingScrollOffset: CGFloat = 0
    private var didLaunch = false
    /// 已经移入废纸篓的路径：挡住扫描过程中迟到的批次，避免删掉的照片又冒出来。
    private var trashedIDs: Set<String> = []
    private var lastTrash: TrashUndo?
    private var selectionAnchorID: String?
    /// 扫到过的目录（含空文件夹）。侧栏的目录结构用它，只在扫描线程写、主线程读。
    private var scannedFolders: [String] = []
    private var inspectorTask: Task<Void, Never>?
    private var inspectorDetailsCache: [String: MediaDetails] = [:]
    /// 右栏 EXIF 缓存上限（和查看器的 40 条一个量级）。
    private static let inspectorCacheLimit = 40
    /// 评分 / 旗标缓存的上限：够铺满好几屏，又不至于跟着滚动无限长。
    private static let recordCacheLimit = 3000
    private var recordOrder: [String] = []
    private var pendingRecordIDs: Set<String> = []
    private var recordLoadTask: Task<Void, Never>?
    /// 扫描期间的重建节流。
    private static let scanRefreshInterval = Duration.milliseconds(250)
    private var scanRefreshTask: Task<Void, Never>?
    private var needsScanRefresh = false
    /// 还有多少批元数据没读完（决定节流什么时候停）。
    private var pendingMetadataBatches = 0
    /// 「刚才那一下点的是谁、什么时候」—— 用来自己认双击（见 `handleCellTap`）。
    private var lastClickItemID: String?
    private var lastClickTime: TimeInterval = 0

    // MARK: - 初始化

    init(persistence: AppPersistence = .shared) {
        self.persistence = persistence
        self.showVideos = persistence.showVideos
        self.sortMode = SortMode(rawValue: persistence.sortMode) ?? .fileName
        self.sortOrder = MediaSortOrder(rawValue: persistence.sortOrder) ?? .ascending
        self.density = MasonryDensity(rawValue: persistence.galleryDensity) ?? .standard
        self.deletePairedRawJPEG = persistence.deletePairedRawJPEG
        self.appearance = AppearanceMode(rawValue: persistence.appearanceMode) ?? .system
        self.showSidebar = persistence.showWorkspaceSidebar
        self.showInspector = persistence.showInspector
        // 侧栏「主题」那格的折叠状态：nil = 没存过（用默认值：展开）。
        self.themeSectionExpanded = persistence.themesExpanded
        self.filter = CatalogFilter(
            minimumRating: persistence.catalogMinimumRating,
            flag: PhotoFlag(rawValue: persistence.catalogFlag),
            includeRejected: persistence.catalogIncludeRejected)
        // 索引库打不开也照常浏览：评分这些功能静默降级，不拦着用户看图。
        self.catalog = (try? MediaCatalog.openDefault())
        if self.catalog == nil {
            DebugLog.log("索引库打不开：评分 / 旗标这次不会保存")
        }
        // 没存过 = 第一次用：先把根展开，让人一眼看见目录结构；存过就照用户收的收。
        self.expandedPaths = Set(persistence.workspaceExpandedPaths ?? [])
        // 空状态里那句「继续上次」。这里要用静态函数：属性还没初始化完，
        // 不能调用实例方法。
        let storedPaths = persistence.workspaceRootPaths
            .filter { FileManager.default.fileExists(atPath: $0) }
        let legacy = storedPaths.isEmpty ? persistence.resolvedRecentFolder() : nil
        self.recentWorkspaceCount = storedPaths.isEmpty ? (legacy == nil ? 0 : 1) : storedPaths.count
        self.recentFolderName = storedPaths.first.map {
            URL(fileURLWithPath: $0).lastPathComponent
        } ?? legacy?.lastPathComponent ?? persistence.recentFolderName
        self.recentFolderAvailable = self.recentWorkspaceCount > 0
    }

    // MARK: - 启动

    func onAppear() {
        DebugLog.log("RootView.onAppear")
        openInitialFolderFromCommandLine()
    }

    /// 支持 `PhotoBrowser <folder>` 这种启动方式，不依赖 SwiftUI 的 onAppear 时机。
    func openInitialFolderFromCommandLine() {
        guard !didLaunch else { return }
        didLaunch = true

        var arguments = Array(CommandLine.arguments.dropFirst())
        if let index = arguments.firstIndex(of: "--debug-log"), index + 1 < arguments.count {
            arguments.removeSubrange(index...(index + 1))
        }
        for argument in arguments where !argument.hasPrefix("-") {
            let url = URL(fileURLWithPath: argument)
            if let folder = DropResolver.folderURL(from: url) {
                openFolder(folder)
                return
            }
        }
        // 没有命令行参数：恢复上次的工作区。
        restoreWorkspace()
    }

    // MARK: - 工作区（一组文件夹）

    /// 打开一个文件夹 = **加进工作区**并切过去。
    ///
    /// 第一次打开就是「工作区 = 这一个文件夹」；之后再打开是往后加，而不是把之前的挤掉 ——
    /// 摄影师的照片本来就在好几个地方（按年份、按项目、待修 / 已修）。不想要的在侧栏移除。
    func openFolder(_ url: URL) {
        addToWorkspace(url)
    }

    func addToWorkspace(_ url: URL) {
        let root = WorkspaceRoot(url: url)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            showBanner("打不开这个文件夹，它可能已经被移动或删除。")
            return
        }

        // 已经在工作区里：切过去就行，不重复扫。
        if roots.contains(where: { $0.id == root.id }) {
            selectPath(root.id)
            persistWorkspace()
            rebuildDisplay()
            return
        }

        if roots.isEmpty { resetWorkspace() }
        roots.append(root)
        selectedPath = root.id
        // 新加的根默认展开：结构是刚打开时最想看到的。
        expandedPaths.insert(root.id)
        persistWorkspace()
        DebugLog.log("工作区 + \(root.url.path)（共 \(roots.count) 个）")
        restartFolderWatcher()
        scan([root], reset: false)
    }

    /// 从工作区移除一个根：它的素材一并撤掉，不动磁盘上的文件。
    func removeRoot(_ id: String) {
        guard let root = roots.first(where: { $0.id == id }) else { return }
        roots.removeAll { $0.id == id }
        let base = root.url.path
        allItems.removeAll { WorkspaceFiltering.isUnder($0.url.path, base) }
        invalidateCompanionIndex()
        scannedFolders = scannedFolders.filter { !WorkspaceFiltering.isUnder($0, base) }
        expandedPaths = expandedPaths.filter { !WorkspaceFiltering.isUnder($0, base) }
        rebuildIndex()
        if let selectedPath, WorkspaceFiltering.isUnder(selectedPath, base) { self.selectedPath = nil }
        persistWorkspace()
        rebuildDisplay()
        if allItems.isEmpty && !isScanning {
            phase = roots.isEmpty ? .empty : .emptyFolder
        }
        DebugLog.log("工作区 - \(base)（剩 \(roots.count) 个）")
        restartFolderWatcher()
    }

    /// 侧栏里点一个文件夹（根或子目录）；nil = 全部素材。
    func selectPath(_ path: String?) {
        guard selectedPath != path else { return }
        selectedPath = path
        if let path { revealAncestors(of: path) }
        persistWorkspace()
        rebuildDisplay()
        // 换了范围以后，选中项可能已经不在网格里了（在别的文件夹下），
        // 那样会剩下「已选 3 项」但一张都没高亮的状态。
        pruneSelectionToDisplay()
    }

    /// 把不在当前网格里的选中项去掉。
    private func pruneSelectionToDisplay() {
        guard !selectedIDs.isEmpty else { return }
        let visible = Set(displayItems.map(\.id))
        let kept = selectedIDs.intersection(visible)
        guard kept.count != selectedIDs.count else { return }
        selectedIDs = kept
        selectedOrder.removeAll { !kept.contains($0) }
        if let anchor = selectionAnchorID, !kept.contains(anchor) { selectionAnchorID = nil }
    }

    // MARK: - 网格里的键盘

    /// 按显示顺序前后移动选中（方向键），并让网格滚过去。
    /// `offset` 由调用方给：左右是 ±1，上下是 ±列数。
    func moveSelection(by offset: Int) {
        guard !displayItems.isEmpty else { return }
        let current = focusedItem.flatMap { item in
            displayItems.firstIndex { $0.id == item.id }
        }
        // 还没有选中时：往后走就从第一张开始，往前走就从最后一张开始。
        let start = current ?? (offset > 0 ? -1 : displayItems.count)
        let index = min(max(start + offset, 0), displayItems.count - 1)
        let id = displayItems[index].id
        selectOnly(id)
        // 复用「滚到某一张」那条通道，方向键走到屏幕外时网格会跟上。
        revealRequestID = id
    }

    // MARK: - 侧栏展开 / 收起

    func isExpanded(_ path: String) -> Bool { expandedPaths.contains(path) }

    func toggleExpanded(_ path: String) {
        if expandedPaths.contains(path) {
            expandedPaths.remove(path)
        } else {
            expandedPaths.insert(path)
        }
        persistExpanded()
    }

    /// 选中某个深层文件夹时，把它上面的每一级都展开 —— 否则选中项藏在自己没展开的父级里。
    private func revealAncestors(of path: String) {
        var changed = false
        for folder in WorkspaceFiltering.chain(to: path, in: roots) where expandedPaths.insert(folder).inserted {
            changed = true
        }
        if changed { persistExpanded() }
    }

    private func persistExpanded() {
        persistence.workspaceExpandedPaths = Array(expandedPaths).sorted()
    }

    private func persistWorkspace() {
        persistence.workspaceRootPaths = roots.map(\.url.path)
        persistence.selectedRootPath = selectedPath
    }

    /// 上次的工作区。
    ///
    /// 工作区列表为空时退回「最近打开的那个文件夹」—— 老版本只存了单个文件夹，
    /// 这样从旧版升上来时上次的文件夹还在，不会白白让用户重选一遍。
    private func recentWorkspaceURLs() -> [URL] {
        let stored = persistence.workspaceRootPaths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if !stored.isEmpty { return stored }
        if let legacy = persistence.resolvedRecentFolder() { return [legacy] }
        return []
    }

    /// 启动时恢复上次的工作区；没有就停在空状态。
    private func restoreWorkspace() {
        let urls = recentWorkspaceURLs()
        guard !urls.isEmpty else { return }
        roots = urls.map { WorkspaceRoot(url: $0) }
        restoreNavigation()
        DebugLog.log("恢复工作区：\(roots.count) 个文件夹")
        restartFolderWatcher()
        scan(roots, reset: true)
    }

    /// 恢复「选中哪个文件夹、展开了哪些」。
    ///
    /// 选中的可能是深层子目录（不只是根），所以要按「在某个根下面」来判断，
    /// 而且还要确认它还在磁盘上 —— 文件夹可能已经被改名或删掉了。
    private func restoreNavigation() {
        // 先把「到底有没有存过展开状态」记下来 —— 下面的 revealAncestors 会写偏好，
        // 之后再判断就已经不是「没存过」了。
        let storedExpansion = persistence.workspaceExpandedPaths

        selectedPath = persistence.selectedRootPath.flatMap { path in
            guard !WorkspaceFiltering.chain(to: path, in: roots).isEmpty,
                  FileManager.default.fileExists(atPath: path) else { return nil }
            return path
        }
        if let selectedPath { revealAncestors(of: selectedPath) }

        // 没存过展开状态 = 第一次用：把根都展开，一眼看见目录结构。
        if storedExpansion == nil {
            expandedPaths.formUnion(roots.map(\.url.path))
            persistExpanded()
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        // 一次可以挑好几个文件夹 —— 工作区本来就是一组。
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "选择"
        panel.message = "选择包含照片或视频的文件夹（可以多选，会加进工作区）"
        if let folderURL { panel.directoryURL = folderURL }
        if panel.runModal() == .OK {
            for url in panel.urls { addToWorkspace(url) }
        }
    }

    func openRecentFolder() {
        let urls = recentWorkspaceURLs()
        guard !urls.isEmpty else {
            recentFolderAvailable = false
            showBanner("上次的工作区已经不可用，请重新选择文件夹。")
            return
        }
        roots = urls.map { WorkspaceRoot(url: $0) }
        restoreNavigation()
        persistWorkspace()
        restartFolderWatcher()
        scan(roots, reset: true)
    }

    /// 扫一个或多个根。`reset` 为真时先把已有素材清掉（重新扫描）。
    private func scan(_ rootsToScan: [WorkspaceRoot], reset: Bool) {
        stopCurrentScan()
        scanGeneration += 1
        let generation = scanGeneration
        if reset { resetWorkspace() }
        guard !rootsToScan.isEmpty else {
            isScanning = false
            return
        }

        isScanning = true
        if allItems.isEmpty { phase = .scanning }
        scanTask = Task { [weak self] in
            // 顺序扫：并发扫多个根不会更快（瓶颈是磁盘），却会让进度和批次顺序乱掉。
            for root in rootsToScan {
                if Task.isCancelled { return }
                // 视频永远扫进来，只是「显示视频」关掉时不进网格 ——
                // 按开关来决定扫不扫，数量统计会跟着错（关掉时视频数是 0，打开也不出现）。
                let scanner = MediaScanner(includeVideos: true, batchSize: 48)
                for await event in scanner.scan(folder: root.url) {
                    guard let self, !Task.isCancelled else { return }
                    self.handle(event, generation: generation)
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.finishScanning(generation: generation)
        }
    }

    func rescan() {
        guard !roots.isEmpty else { return }
        scan(roots, reset: true)
    }

    func closeFolder() {
        stopCurrentScan()
        roots = []
        selectedPath = nil
        expandedPaths = []
        scannedFolders = []
        resetWorkspace()
        persistWorkspace()
        persistExpanded()
        isScanning = false
        phase = .empty
        restartFolderWatcher()
    }

    /// 清空工作区里的素材（不动根列表）。开第一个根、重新扫描时用。
    private func resetWorkspace() {
        allItems = []
        invalidateCompanionIndex()
        displayItems = []
        indexByID = [:]
        counts = MediaCounts()
        scopeCounts = MediaCounts()
        issueCount = 0
        metadataResolvedCount = 0
        viewerItemID = nil
        pendingTopItemID = nil
        pendingScrollOffset = 0
        didHandleRestore = false
        selectedIDs = []
        selectedOrder = []
        selectionAnchorID = nil
        trashedIDs = []
        lastTrash = nil
        workspaceTree = []
        scannedFolders = []
    }

    /// 重建「id → 下标」索引（移除根、批量改动之后用）。
    private func rebuildIndex() {
        var map: [String: Int] = [:]
        for (index, item) in allItems.enumerated() { map[item.id] = index }
        indexByID = map
    }

    private func stopCurrentScan() {
        scanTask?.cancel()
        scanTask = nil
        stopDisplayRefresh()
        // 被取消的元数据任务不会再回来把计数减掉，这里手动归零，
        // 否则节流器会以为自己还在等元数据、一直空转。
        pendingMetadataBatches = 0
        for task in metadataTasks { task.cancel() }
        metadataTasks.removeAll()
        isScanning = false
    }

    // MARK: - 扫描事件

    private func handle(_ event: ScanEvent, generation: Int) {
        guard generation == scanGeneration else { return }

        switch event {
        case .batch(let items):
            append(items)
        case .folders(let paths):
            // 目录结构先攒着，等这一批素材出来一起重建（每个目录都重建一次太浪费）。
            scannedFolders.append(contentsOf: paths)
        case .issue(let issue):
            issueCount += 1
            if issueCount <= 2 {
                showBanner("部分内容无法读取：\(issue.path)")
            }
        case .failed(let message):
            isScanning = false
            phase = .failed(message)
            showBanner(message, actionTitle: "重新选择文件夹") { [weak self] in
                self?.chooseFolder()
            }
        case .finished:
            // 一个根扫完了。多个根是顺序扫的，等最后一个扫完再收尾（`finishScanning`）。
            break
        }
    }

    private func append(_ items: [MediaItem]) {
        // 扫描期间被删掉的文件可能还在后续批次里，这里挡掉。
        let fresh = trashedIDs.isEmpty ? items : items.filter { !trashedIDs.contains($0.id) }
        for item in fresh {
            indexByID[item.id] = allItems.count
            allItems.append(item)
            counts.add(item.kind)
            invalidateCompanionIndex()
        }
        scheduleDisplayRefresh()
        resolveMetadata(for: fresh)
    }

    /// 所有根都扫完了：定稿显示、切换阶段、把读不了的统计告诉用户。
    private func finishScanning(generation: Int) {
        guard generation == scanGeneration else { return }
        isScanning = false
        // 重扫会让上一次「找相似」的结果失效（照片可能已经被移走），直接退出那个状态。
        if isFindingSimilar {
            similarAnchor = nil
            similarMatchIDs = []
            similarComparedCount = 0
        }
        // 扫完库内容可能变了（新照片进了库）：主题数字置脏，下面那次重建会顺手算。
        themesNeedRefresh = true
        rebuildDisplay()
        dropSelectionIfVanished()
        if allItems.isEmpty {
            phase = roots.isEmpty ? .empty : .emptyFolder
        } else {
            phase = .gallery
        }
        if issueCount > 0 {
            showBanner("有 \(issueCount) 个文件或子文件夹无法读取，已跳过。")
        }
        DebugLog.log("扫描完成：\(roots.count) 个文件夹 · \(allItems.count) 个素材")
        // 扫完之后目录清单也变了（可能有空目录），同组索引要重建一次。
        companionIndexCache = nil
        // 库和磁盘对一遍：补指纹、认回改名/移动的照片、清掉确实不在的记录。
        reconcileCatalog()
        // 新加进来的照片自动补跑内容分析：不用再手动点菜单。
        // 只处理「没有当前模型标签」的照片，所以重复扫描、切换文件夹都不会重算。
        if !isAnalyzing {
            analyzeLibrary(announce: false)
        }
    }

    /// 选中的文件夹可能已经被移走或改名（侧栏里没有它了），那就退回「全部素材」。
    ///
    /// 否则会出现「标题报着一个不存在的文件夹、网格空着、侧栏没有任何一行是高亮的」这种
    /// 说不清的状态。
    private func dropSelectionIfVanished() {
        guard let selectedPath, !WorkspaceTree.contains(selectedPath, in: workspaceTree) else { return }
        self.selectedPath = nil
        persistWorkspace()
        rebuildDisplay()
    }

    /// 在扫描过程中只过滤不排序，避免照片墙在扫描期间不断重排。
    /// 网格现在要不要按当前的排序依据重排。
    ///
    /// **只有扫描期间不排** —— 边读边跳很难看。
    ///
    /// 其它时候一律要排。这条以前是每次调用时手填的参数（`applySort:`），
    /// 于是「删除之后忘了传 true」就出过一次事故：
    /// `allItems` 是**扫描顺序**（一个目录一段），网格显示的是**排序后**的顺序，
    /// 不重排 = 删一张照片，整墙从「按拍摄时间」退回「按目录分段」。
    /// 参数去掉之后，这种事没法再发生。
    private var shouldSortDisplay: Bool { !isScanning }

    private func rebuildDisplay() {
        if themesNeedRefresh {
            themesNeedRefresh = false
            refreshThemeCounts()
        }
        // 「有多少」和「显示哪些」是两件事：
        // 数量（侧栏、顶栏）永远报工作区里真实有多少 —— 含视频，不看「显示视频」开关；
        // 开关只管网格里放不放视频。混在一起的话，关掉开关数量就跟着少一截。
        counts = .of(allItems)
        workspaceTree = WorkspaceTree.build(folders: scannedFolders, items: allItems, roots: roots)

        let scoped = WorkspaceFiltering.items(allItems, under: selectedPath)
        scopeCounts = .of(scoped)
        var items = showVideos ? scoped : scoped.filter { !$0.kind.isVideo }

        // 评分 / 旗标 / 标签的筛选。注意只筛「网格」，不动侧栏的目录数量 ——
        // 文件夹里有多少东西是事实，不因为你正在筛 4 星而改变。
        if filter.isActive, let catalog {
            let allowed = Set(catalog.matchingPaths(filter))
            items = items.filter { allowed.contains($0.id) }
        }

        // 主题（按内容分的桶）。和文件夹正交，所以放在目录范围之后单独再筛一次。
        if let theme = selectedTheme, let catalog {
            let allowed = Set(catalog.paths(matchingLabels: theme.labels))
            items = items.filter { allowed.contains($0.id) }
        }

        // 「找相似」：只留这次命中的那些（含锚点自己）。
        if isFindingSimilar {
            items = items.filter { similarMatchIDs.contains($0.id) }
        }

        // 搜索：标签（中文先过映射表）或文件名。
        if isSearching, let catalog {
            let wanted = searchLabels
            let matched = Set(catalog.paths(matchingLabels: wanted))
            let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            items = items.filter { item in
                matched.contains(item.id) || item.fileName.lowercased().contains(needle)
            }
        }

        if shouldSortDisplay {
            items = MediaSorting.sorted(items, by: sortMode, order: sortOrder)
        }
        // 注意：MediaItem 只按 id 判等，因此这里不能做去重判断，
        // 否则解析出尺寸 / 时长后 UI 不会刷新。
        displayItems = items
    }

    /// 加载期间（扫描 + 元数据补齐）的刷新节流。
    ///
    /// 原来每读进一批（48 张）就整体重建一次：统计 + 目录树 + 过滤 + 排序 + 读一遍评分标签。
    /// 照片一多就是平方级的活：10 万张要重建两千次，每次重算 10 万条、还要重排一次序。
    /// 扫描结束后元数据还会陆续回来（那边一批同样触发一次重排），所以这里是
    /// 「扫描中**或**还有元数据没读完」都走节流，两者都结束才定稿一次。
    /// 观感上反而更稳：不再一批一跳。
    private func scheduleDisplayRefresh() {
        needsScanRefresh = true
        guard scanRefreshTask == nil else { return }
        scanRefreshTask = Task { [weak self] in
            defer { self?.scanRefreshTask = nil }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.scanRefreshInterval)
                guard let self, !Task.isCancelled else { return }
                guard self.isScanning || self.pendingMetadataBatches > 0 else { return }
                if self.needsScanRefresh {
                    self.needsScanRefresh = false
                    // 扫描期间先不排序（避免边读边跳），扫描结束后每次刷新都带着排序 ——
                    // 否则元数据补齐那段时间会看到「先变回扫描顺序、最后再跳一次」。
                    self.rebuildDisplay()
                }
            }
        }
    }

    private func stopDisplayRefresh() {
        scanRefreshTask?.cancel()
        scanRefreshTask = nil
        needsScanRefresh = false
    }

    /// 元数据全部读完：定稿一次（按拍摄时间排序），然后停掉节流。
    private func finishLoadingRefresh() {
        guard !isScanning, pendingMetadataBatches == 0 else { return }
        stopDisplayRefresh()
        rebuildDisplay()
    }

    // MARK: - 元数据（渐进解析，不阻塞 UI）

    private func resolveMetadata(for batch: [MediaItem]) {
        let entries = batch.map { (id: $0.id, url: $0.url, kind: $0.kind) }
        let generation = scanGeneration
        pendingMetadataBatches += 1

        let task = Task { [weak self] in
            let results = await Self.resolveMetadata(entries: entries)
            guard let self, !Task.isCancelled, generation == self.scanGeneration else { return }
            self.applyMetadata(results)
            self.pendingMetadataBatches -= 1
            self.finishLoadingRefresh()
        }
        metadataTasks.append(task)
        if metadataTasks.count > 256 {
            metadataTasks.removeFirst(metadataTasks.count - 256)
        }
    }

    nonisolated private static func resolveMetadata(
        entries: [(id: String, url: URL, kind: MediaKind)]
    ) async -> [String: MediaMetadata] {
        var results: [String: MediaMetadata] = [:]
        let chunkSize = 6
        var start = 0
        while start < entries.count {
            if Task.isCancelled { break }
            let end = min(start + chunkSize, entries.count)
            let chunk = Array(entries[start..<end])
            await withTaskGroup(of: (String, MediaMetadata).self) { group in
                for entry in chunk {
                    group.addTask {
                        let metadata = await MediaMetadataReader.read(url: entry.url, kind: entry.kind)
                        return (entry.id, metadata)
                    }
                }
                for await pair in group {
                    results[pair.0] = pair.1
                }
            }
            start = end
        }
        return results
    }

    private func applyMetadata(_ results: [String: MediaMetadata]) {
        guard !results.isEmpty else { return }
        var changed = false

        for (id, metadata) in results {
            guard let index = indexByID[id], allItems.indices.contains(index) else { continue }
            var item = allItems[index]
            if let size = metadata.pixelSize { item.pixelSize = size }
            item.duration = metadata.duration
            item.captureDate = metadata.captureDate
            item.isPlayable = metadata.isPlayable
            item.metadataResolved = true
            allItems[index] = item
            metadataResolvedCount += 1
            changed = true
        }

        guard changed else { return }
        // 扫描结束后才按拍摄时间重排，避免扫描期间跳动。
        scheduleDisplayRefresh()
    }

    // MARK: - 瀑布流选择

    var hasSelection: Bool { !selectedIDs.isEmpty }
    var selectionCount: Int { selectedIDs.count }

    func isSelected(_ id: String) -> Bool { selectedIDs.contains(id) }

    /// 按选中顺序排列的条目，供排版使用。
    var orderedSelection: [MediaItem] {
        selectedOrder.compactMap { id in
            guard let index = indexByID[id], allItems.indices.contains(index) else { return nil }
            return allItems[index]
        }
    }

    /// 要分享的文件：**有选中就分享选中的，没选中就分享当前筛选出来的那些**。
    ///
    /// 这正是「按星级筛完 → AirDrop 发出去」那条路：
    /// 筛完不选也能一键把结果发走。
    var shareableItems: [MediaItem] {
        hasSelection ? orderedSelection : displayItems
    }

    /// 要分享的文件的路径。
    var shareableURLs: [URL] {
        shareableItems.map(\.url)
    }

    /// 分享的来源说明（按钮上写着）。
    var shareSourceDescription: String {
        hasSelection ? "选中的 \(selectionCount) 项" : "筛选出的 \(displayItems.count) 项"
    }

    /// 把当前筛选出来的（或者选中的）文件用 AirDrop 发出去。
    ///
    /// 走系统分享面板 —— iPhone、iPad、Mac 都能收，用户不用装任何东西。
    func airDropShare() {
        let urls = shareableURLs
        guard !urls.isEmpty else {
            showBanner("没有可分享的文件。")
            return
        }
        guard AirDropSharer.share(urls) else {
            showBanner("弹不出分享面板 —— 先把 App 的窗口点一下。")
            return
        }
        showBanner("正在分享 \(urls.count) 个文件（\(shareSourceDescription)）…")
    }

    /// 调整选中项的顺序（排版里的素材列表拖拽 / 上下移动）。
    func moveSelection(fromOffsets source: IndexSet, toOffset destination: Int) {
        selectedOrder.move(fromOffsets: source, toOffset: destination)
    }

    /// 普通点击打开查看器并清空选择；⌘ 点击加减单项；⇧ 点击按当前顺序连选。
    func handleCellTap(itemID: String, command: Bool, shift: Bool) {
        if command {
            forgetClickChain()
            toggleSelection(itemID)
            return
        }
        if shift, let anchor = selectionAnchorID ?? selectedIDs.first {
            forgetClickChain()
            selectRange(from: anchor, to: itemID)
            return
        }

        // 普通点击 = 立刻选中。挑片时最频繁的动作是「看下一张」，进全屏会一直打断节奏；
        // 看大图走双击 / 回车。
        //
        // 双击是自己数的，不是让 SwiftUI 的 `count: 2` 手势去数：同一个格子上挂
        // 「单击 + 双击」两件套时，SwiftUI 必须等系统双击间隔过完、确认没有第二下，
        // 才敢把第一下当单击交出来 —— 每次单击选中都要多等 0.3–0.5 秒，而且这个时长
        // 跟着系统「双击速度」变。这里第一下先无条件选中（第二下再点同一张是无害的），
        // 于是单击零延迟，双击照旧。
        let now = ProcessInfo.processInfo.systemUptime
        if lastClickItemID == itemID, now - lastClickTime < NSEvent.doubleClickInterval {
            forgetClickChain()
            openViewer(itemID: itemID)
            return
        }
        lastClickItemID = itemID
        lastClickTime = now
        selectOnly(itemID)
    }

    /// 打断双击链：⌘ / ⇧ 点击、以及真的进了查看器之后，下一次点击都该算「第一下」。
    private func forgetClickChain() {
        lastClickItemID = nil
        lastClickTime = 0
    }

    /// 只选这一张。
    private func selectOnly(_ id: String) {
        guard displayItems.contains(where: { $0.id == id }) else { return }
        selectedIDs = [id]
        selectedOrder = [id]
        selectionAnchorID = id
    }

    func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            selectedOrder.removeAll { $0 == id }
        } else {
            selectedIDs.insert(id)
            selectedOrder.append(id)
        }
        selectionAnchorID = id
    }

    func selectRange(from anchorID: String, to targetID: String) {
        guard let start = displayItems.firstIndex(where: { $0.id == anchorID }),
              let end = displayItems.firstIndex(where: { $0.id == targetID }) else { return }
        let range = start <= end ? start...end : end...start
        let ids = displayItems[range].map(\.id)
        let added = ids.filter { !selectedIDs.contains($0) }
        selectedIDs.formUnion(ids)
        selectedOrder.append(contentsOf: added)
    }

    func selectAll() {
        guard !displayItems.isEmpty else { return }
        selectedIDs = Set(displayItems.map(\.id))
        selectedOrder = displayItems.map(\.id)
        selectionAnchorID = displayItems.first?.id
    }

    func clearSelection() {
        selectedIDs = []
        selectedOrder = []
        selectionAnchorID = nil
    }

    // MARK: - 删除（移到废纸篓）

    // MARK: - 排版

    /// 顶栏「排版」浮层是否开着。
    ///
    /// 放在这里（而不是顶栏自己的 `@State`）是因为网格键盘要据此让路：popover 不抢
    /// 键盘焦点，按键照样发到主窗口 —— 不挡住的话，空格会在浮层后面把查看器打开。
    @Published var isLayoutPickerPresented = false

    /// 非 nil 时弹出排版面板。
    @Published var layoutStudio: LayoutStudioRequest?

    func openLayoutStudio(kind: LayoutKind) {
        openLayoutStudio(with: orderedSelection, kind: kind)
    }

    /// 指定素材打开排版面板（查看器里就是「用当前这一张」）。
    func openLayoutStudio(with items: [MediaItem], kind: LayoutKind) {
        // 排版渲染走 ImageIO 解码，视频用不了。
        let stills = items.filter { $0.kind.isStill }
        guard !stills.isEmpty else {
            showBanner("视频不能用于排版，请选照片。")
            return
        }
        if stills.count < items.count {
            showBanner("已跳过 \(items.count - stills.count) 个视频，排版只用照片。")
        }
        layoutStudio = LayoutStudioRequest(items: stills, kind: kind)
    }

    func closeLayoutStudio() {
        layoutStudio = nil
    }

    // MARK: - AI 编辑

    /// 非 nil 时弹出 AI 编辑工作台。
    ///
    /// 和排版并列的另一条支线：排版是「N 张进、1 张出」的几何合成，
    /// AI 编辑是「N 张进、每张各改一张」的内容改写，所以那边的东西这里一样都不通用。
    @Published var aiStudio: AIStudioRequest?

    func openAIStudio(presetID: String? = nil) {
        openAIStudio(with: orderedSelection, presetID: presetID)
    }

    /// 指定素材打开工作台（查看器里就是「用当前这一张」）。
    func openAIStudio(with items: [MediaItem], presetID: String? = nil) {
        // AI 编辑吃的是静态图，视频用不了。
        let stills = items.filter { $0.kind.isStill }
        guard !stills.isEmpty else {
            showBanner("视频不能用于 AI 编辑，请选照片。")
            return
        }
        if stills.count < items.count {
            showBanner("已跳过 \(items.count - stills.count) 个视频，AI 编辑只用照片。")
        }
        aiStudio = AIStudioRequest(
            items: stills,
            presetID: presetID,
            catalog: catalog,
            persistence: persistence)
    }

    func closeAIStudio() {
        aiStudio = nil
    }

    /// 当前上下文里有没有可删除的东西：查看器打开着，或者瀑布流里有选中项。
    var canDeleteFromContext: Bool { viewerItemID != nil || hasSelection }

    /// 菜单 / 快捷键入口：查看器优先，其次是瀑布流里选中的那批。
    func deleteFromContext() {
        if let viewerItemID {
            moveToTrash([viewerItemID])
        } else if !selectedIDs.isEmpty {
            moveToTrash(Array(selectedIDs))
        }
    }

    func deleteSelection() {
        moveToTrash(Array(selectedIDs))
    }

    /// 非 nil 时弹出「整理文件夹」面板。
    @Published var organizer: OrganizerRequest?

    /// 打开整理面板。默认把工作区的第一个根当作源文件夹 ——
    /// 用户的典型流程就是「把一堆文件丢进工作区文件夹 → 点这个按钮」。
    func openOrganizer() {
        organizer = OrganizerRequest(suggestedSource: roots.first?.url)
    }

    func closeOrganizer() {
        organizer = nil
    }

    /// 整理完之后，把工作区对上磁盘。
    ///
    /// 只对账**变动过的那几个目录**（源目录 + 新建出来的分类目录），
    /// 不做全量重扫 —— 十万张的库重扫一次要几十秒。
    func refreshAfterOrganizing(directories: [URL]) {
        guard !directories.isEmpty else { return }
        Task {
            await reconcileDirectories(Set(directories.map(\.path)))
        }
    }

    // MARK: - 同组文件（HIF / RAW 配对）

    /// 同组文件索引。素材变了要重建，所以带一个版本号做缓存。
    private var companionIndexCache: CompanionIndex?
    private var itemsRevision = 0

    /// 素材增删之后调用：让同组索引下次访问时重建。
    ///
    /// 扫描期间**不清缓存** —— 素材一批批进来，每批都重建一次索引太贵（十万张就是十万次）。
    /// 扫完（`finishScanning`）再统一清一次。
    private func invalidateCompanionIndex() {
        itemsRevision += 1
        if !isScanning { companionIndexCache = nil }
    }

    private var companionIndex: CompanionIndex {
        if let companionIndexCache { return companionIndexCache }
        // 把已知的目录也喂进去 —— 空目录也要给：
        // 用户把 `HIF/` 里那张删光之后，目录还在但一个文件都不剩，
        // 光看素材看不见它，不给的话那一整个目录的 RAW 都会被漏掉。
        let index = CompanionIndex(items: allItems, directories: scannedFolders)
        companionIndexCache = index
        return index
    }

    /// 某个文件在同一来源目录里的同组文件（RAW ↔ 压缩 RAW ↔ 预览图）。
    func companions(of item: MediaItem) -> [CompanionIndex.Companion] {
        companionIndex.companions(of: item)
    }

    /// 这一张是不是「孤儿 RAW」（同组的压缩 RAW 已经不在了）。
    func isOrphanRaw(_ item: MediaItem) -> Bool {
        guard item.kind == .raw else { return false }
        return companionIndex.orphanRaws.contains { $0.id == item.id }
    }

    /// 「孤儿 RAW」：RAW 还在，但同组的压缩 RAW 已经被删了。
    ///
    /// 这就是「HIF 和 RAW 对不上」的那批文件 —— 通常是挑片时删了 HIF（或删了打星的那张），
    /// RAW 就留下了。删掉多余的 RAW 能省下几十 GB。
    func orphanRawItems() -> [MediaItem] {
        companionIndex.orphanRaws
    }

    /// 同组里已经没了对应件的「孤儿压缩 RAW」。
    func orphanCompressedRawItems() -> [MediaItem] {
        companionIndex.orphanCompressedRaws
    }

    /// 菜单上的角标用：有多少个孤儿 RAW 可清理。
    var orphanRawCount: Int {
        guard !isScanning else { return 0 }
        return companionIndex.orphanRaws.count
    }

    /// 「清理孤儿 RAW」的二次确认请求。非 nil 时界面弹确认框。
    @Published var orphanRawCleanupRequest: OrphanRawCleanupRequest?

    /// 菜单入口：先把要删的清单算出来，交给用户确认，不直接删。
    ///
    /// 一次删几十个几十 MB 的 RAW 是大事，不能一个菜单点击就直接发生。
    func confirmDeleteOrphanRaws() {
        let orphans = orphanRawItems()
        guard !orphans.isEmpty else {
            showBanner("没有孤儿 RAW —— 每个 RAW 都还有同组的文件。")
            return
        }
        orphanRawCleanupRequest = OrphanRawCleanupRequest(
            count: orphans.count,
            totalBytes: orphans.reduce(Int64(0)) { $0 + $1.fileSize },
            samples: orphans.prefix(5).map(\.fileName))
    }

    /// 用户确认了：真的删。
    func performOrphanRawCleanup() {
        orphanRawCleanupRequest = nil
        deleteOrphanRaws()
    }

    /// 用户取消了。
    func cancelOrphanRawCleanup() {
        orphanRawCleanupRequest = nil
    }

    /// 删掉某个文件的同组文件（比如删了 HIF，顺便把 RAW 也删掉）。
    func deleteCompanions(of item: MediaItem) {
        let companions = companions(of: item)
        guard !companions.isEmpty else {
            showBanner("这个文件没有同组的 RAW / 压缩 RAW。")
            return
        }
        let names = companions.map(\.item.fileName).joined(separator: "、")
        moveToTrash(companions.map(\.item.id))
        showBanner("已把同组文件移到废纸篓：\(names)", duration: 6)
    }

    /// 清理孤儿 RAW：RAW 的同组文件已经没了的那些。
    func deleteOrphanRaws() {
        let orphans = orphanRawItems()
        guard !orphans.isEmpty else {
            showBanner("没有孤儿 RAW —— 每个 RAW 都还有同组的文件。")
            return
        }
        let bytes = orphans.reduce(Int64(0)) { $0 + $1.fileSize }
        moveToTrash(orphans.map(\.id))
        showBanner(
            "已把 \(orphans.count) 个孤儿 RAW 移到废纸篓（\(MediaFormat.bytes(bytes))）",
            duration: 10)
    }

    // MARK: - 磁盘变化感知

    /// 目录监听器。盯着工作区的根，磁盘上文件一有增删就回调。
    private var folderWatcher: FolderWatcher?

    /// 变化回调里攒下来、等着合并处理的目录。
    private var pendingChangeDirectories: Set<String> = []

    /// 防抖：连续变化（拷贝一批照片进来）只处理一次。
    private var changeDebounceTask: Task<Void, Never>?

    /// 磁盘变了以后延迟多久去对账（秒）。
    ///
    /// FSEvents 自己已经有一秒的合并窗口，这里再等一下是为了让「拷贝进行中」
    /// 这种半成品状态尽量过去 —— 否则会读到还没写完的文件。
    private static let changeDebounceInterval: Duration = .milliseconds(1200)

    /// 重新按当前工作区的根建立监听。
    ///
    /// 根变了（加文件夹 / 移除文件夹 / 关闭工作区）就要重建 —— 监听的是路径，不是内容。
    func restartFolderWatcher() {
        folderWatcher?.stop()
        folderWatcher = nil
        changeDebounceTask?.cancel()
        changeDebounceTask = nil
        pendingChangeDirectories.removeAll()

        guard !roots.isEmpty else { return }
        let watcher = FolderWatcher(paths: roots.map(\.url)) { [weak self] paths in
            Task { @MainActor [weak self] in
                self?.enqueueDiskChanges(paths)
            }
        }
        watcher.start()
        folderWatcher = watcher
        DebugLog.log("开始监听磁盘变化：\(roots.count) 个根")
    }

    /// 攒下变化，等防抖窗口过了统一处理。
    private func enqueueDiskChanges(_ paths: [URL]) {
        for path in paths {
            pendingChangeDirectories.insert(path.path)
        }
        changeDebounceTask?.cancel()
        changeDebounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: Self.changeDebounceInterval)
            guard !Task.isCancelled else { return }
            let directories = self.pendingChangeDirectories
            self.pendingChangeDirectories.removeAll()
            await self.reconcileDirectories(directories)
        }
    }

    /// 对账：把「磁盘上这几个目录现在什么样」和「内存里记着什么样」比一遍。
    ///
    /// 只查变动的那几个目录 —— 全量重扫十万张要几十秒，而实际变动的通常只有一两个文件夹。
    private func reconcileDirectories(_ directoryPaths: Set<String>) async {
        guard !directoryPaths.isEmpty, !isScanning else { return }

        let directories = directoryPaths.map { URL(fileURLWithPath: $0) }
        // 只处理工作区内的目录（监听范围之外的改动与自己无关）。
        let relevant = directories.filter { directory in
            roots.contains { WorkspaceFiltering.isUnder(directory.path, $0.url.path) }
        }
        guard !relevant.isEmpty else { return }

        // 快照在后台读，别占着主线程。
        let snapshots = await Task.detached(priority: .utility) {
            relevant.map { directory -> (URL, [MediaItem]) in
                (directory, DirectorySnapshot.items(in: directory))
            }
        }.value

        var added: [MediaItem] = []
        var removed: [MediaItem] = []
        var modified: [MediaItem] = []

        for (directory, snapshot) in snapshots {
            let existing = allItems.filter {
                $0.url.deletingLastPathComponent().path == directory.path
            }
            let delta = DirectoryDelta.diff(snapshot: snapshot, existing: existing)
            added.append(contentsOf: delta.added)
            removed.append(contentsOf: delta.removed)
            modified.append(contentsOf: delta.modified)
        }

        guard !added.isEmpty || !removed.isEmpty || !modified.isEmpty else { return }

        // 整个目录被删掉了：侧栏里那个空壳也得去掉。
        for directory in directories where !FileManager.default.fileExists(atPath: directory.path) {
            scannedFolders.removeAll { WorkspaceFiltering.isUnder($0, directory.path) }
        }

        // 被移走的条目：从列表里去掉（文件已经不在磁盘上，不是我们删的，所以不进废纸篓）。
        if !removed.isEmpty {
            let removedIDs = Set(removed.map(\.id))
            allItems.removeAll { removedIDs.contains($0.id) }
            for item in removed { counts.remove(item.kind) }
            selectedIDs.subtract(removedIDs)
            selectedOrder.removeAll { removedIDs.contains($0) }
            if let current = viewerItemID, removedIDs.contains(current) {
                viewerItemID = survivorID(after: current, removing: removedIDs)
            }
            invalidateCompanionIndex()
        }

        // 新出现的条目：补进列表，后台解元数据。
        if !added.isEmpty {
            for item in added {
                indexByID[item.id] = allItems.count
                allItems.append(item)
                counts.add(item.kind)
            }
            invalidateCompanionIndex()
            resolveMetadata(for: added)
        }

        // 内容变了的：更新大小和时间（缩略图缓存也换掉）。
        if !modified.isEmpty {
            for item in modified {
                guard let index = indexByID[item.id], allItems.indices.contains(index) else { continue }
                let old = allItems[index]
                // `fileSize` 是不可变的，所以要造一个新的条目 —— 但已经解析出来的
                // 尺寸 / 时长 / 拍摄时间要留着，不能因为重新对账就丢掉。
                let updated = MediaItem(
                    url: old.url,
                    kind: old.kind,
                    fileSize: item.fileSize,
                    pixelSize: old.pixelSize,
                    duration: old.duration,
                    captureDate: old.captureDate,
                    fileDate: item.fileDate,
                    isPlayable: old.isPlayable,
                    metadataResolved: old.metadataResolved)
                allItems[index] = updated
                evictCaches(for: item.url)
            }
        }

        reindex()
        rebuildDisplay()
        dropSelectionIfVanished()
        reconcileCatalog()

        let summary = "磁盘有变化：新增 \(added.count) · 移除 \(removed.count) · 更新 \(modified.count)"
        DebugLog.log(summary)
        showBanner(summary, duration: 4)
    }

    /// 把指定条目移到废纸篓（永远可恢复，不做永久删除）。
    func moveToTrash(_ ids: [String]) {
        guard !ids.isEmpty else { return }

        let requested = Set(ids)
        let expanded = MediaPairing.expand(
            ids: requested,
            in: allItems,
            pairRawAndPhoto: deletePairedRawJPEG)
        let byID = Dictionary(allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let targets = expanded.compactMap { byID[$0] }
        guard !targets.isEmpty else { return }

        let paired = expanded.count > requested.count
        let urls = targets.map(\.url)
        let generation = scanGeneration
        let service = trashService

        Task { [weak self] in
            let results = await Task.detached(priority: .userInitiated) {
                service.moveToTrash(urls: urls)
            }.value
            guard let self, generation == self.scanGeneration else { return }
            self.applyTrash(results, paired: paired)
        }
    }

    private func applyTrash(_ results: [TrashResult], paired: Bool) {
        let succeeded = results.filter(\.succeeded)
        let failures = results.filter { !$0.succeeded }

        guard !succeeded.isEmpty else {
            showBanner("删除失败：\(failures.first?.error ?? "未知错误")")
            return
        }

        let removedIDs = Set(succeeded.map(\.id))
        let removedEntries = allItems.enumerated()
            .filter { removedIDs.contains($0.element.id) }
            .map { (index: $0.offset, item: $0.element) }
        guard !removedEntries.isEmpty else { return }

        // 先把查看器指向幸存的那一张，再移除数据。
        // 这几步都在同一轮同步执行，SwiftUI 只会渲染最终状态，
        // 不会出现大图先变空白、再重新出现的中间帧。
        if let current = viewerItemID, removedIDs.contains(current) {
            viewerItemID = survivorID(after: current, removing: removedIDs)
        }

        allItems.removeAll { removedIDs.contains($0.id) }
        invalidateCompanionIndex()
        reindex()
        for entry in removedEntries { counts.remove(entry.item.kind) }
        trashedIDs.formUnion(removedIDs)
        for result in succeeded { evictCaches(for: result.originalURL) }
        // 故意**不删**索引里的行：废纸篓是可以撤销的，撤销回来时评分和旗标应该还在。
        // 代价是长期不撤销会留下孤儿行（每行约 2 KB），以后要在「维护」里清一次。

        selectedIDs.subtract(removedIDs)
        selectedOrder.removeAll { removedIDs.contains($0) }
        if let anchor = selectionAnchorID, removedIDs.contains(anchor) { selectionAnchorID = nil }

        // 删完要**重新按当前的排序依据排一遍**。
        //
        // 这里原来写的是 `applySort: false`，理由大概是「别让列表在删除时跳一下」——
        // 但效果正相反：`allItems` 是**扫描顺序**（一个目录一段），而网格显示的是
        // **排序后**的顺序（默认按拍摄时间）。不重新排序 = 网格从「按时间排的」
        // 整个退回「按目录分段的」，删一张照片整墙就重排一次。
        //
        // 实测（赤柱，274 个文件）：删掉一张后前 20 个位置有 19 个变了。
        rebuildDisplay()

        lastTrash = TrashUndo(
            entries: removedEntries,
            results: succeeded.filter(\.canRestore))
        persistence.lastViewedItemPath = viewerItemID

        if allItems.isEmpty {
            viewerItemID = nil
            phase = .emptyFolder
        }

        var message = "已把 \(removedEntries.count) 项移到废纸篓"
        if paired && removedEntries.count > 1 { message += "（含同名的 RAW / JPEG）" }
        if !failures.isEmpty { message += "，\(failures.count) 项失败" }
        showBanner(message, actionTitle: "撤销", duration: 10) { [weak self] in
            self?.undoLastTrash()
        }
    }

    /// 撤销上一次删除：把文件从废纸篓挪回原位，并按原下标插回列表。
    func undoLastTrash() {
        guard let undo = lastTrash, !undo.results.isEmpty else {
            showBanner("没有可撤销的删除。")
            return
        }
        lastTrash = nil

        let restorable = undo.results
        let generation = scanGeneration
        let entries = undo.entries

        Task { [weak self] in
            let failures = await Task.detached(priority: .userInitiated) { () -> [String: String] in
                var failed: [String: String] = [:]
                for result in restorable {
                    guard let from = result.trashedURL else { continue }
                    do {
                        try FileManager.default.moveItem(at: from, to: result.originalURL)
                    } catch {
                        failed[result.id] = (error as NSError).localizedDescription
                    }
                }
                return failed
            }.value

            guard let self, generation == self.scanGeneration else { return }
            let restored = entries.filter { !failures.keys.contains($0.item.id) }
            self.reinsert(restored)

            if failures.isEmpty {
                self.showBanner("已撤销，恢复 \(restored.count) 项")
            } else {
                self.showBanner("恢复了 \(restored.count) 项，\(failures.count) 项失败：\(failures.values.first ?? "")")
            }
        }
    }

    /// 按原下标插回，保持删除前的顺序。
    private func reinsert(_ entries: [(index: Int, item: MediaItem)]) {
        guard !entries.isEmpty else { return }
        for entry in entries.sorted(by: { $0.index < $1.index }) {
            guard !allItems.contains(where: { $0.id == entry.item.id }) else { continue }
            allItems.insert(entry.item, at: min(entry.index, allItems.count))
            invalidateCompanionIndex()
            counts.add(entry.item.kind)
            trashedIDs.remove(entry.item.id)
        }
        reindex()
        // 撤销也一样要重新排序 —— 理由同 `applyTrash`：不排就是退回扫描顺序。
        rebuildDisplay()
        if phase == .emptyFolder, !allItems.isEmpty { phase = .gallery }
    }

    /// 删掉某个条目后，查看器应该落到哪一张。
    private func survivorID(after id: String, removing removed: Set<String>) -> String? {
        ViewerAdvance.survivor(after: id, removing: removed, in: displayItems)
    }

    /// 删除后重建下标表：`indexByID` 存的是 `allItems` 的下标，删中间一项会让后面全部错位。
    private func reindex() {
        indexByID.removeAll(keepingCapacity: true)
        indexByID.reserveCapacity(allItems.count)
        for (index, item) in allItems.enumerated() { indexByID[item.id] = index }
    }

    private func evictCaches(for url: URL) {
        ThumbnailProvider.shared.evict(url: url)
        ImageLoader.evict(url: url)
    }

    // MARK: - 查看器

    var currentViewerItem: MediaItem? {
        guard let viewerItemID else { return nil }
        return displayItems.first { $0.id == viewerItemID }
    }

    var currentViewerIndex: Int? {
        guard let viewerItemID else { return nil }
        return displayItems.firstIndex { $0.id == viewerItemID }
    }

    func openViewer(itemID: String) {
        guard displayItems.contains(where: { $0.id == itemID }) else { return }
        viewerItemID = itemID
        persistence.lastViewedItemPath = itemID
        flushPendingPersistence()
    }

    func closeViewer() {
        // 退回网格时停在刚才那张：选中它，并让照片墙滚过去 ——
        // 「看一眼大图 → 退出 → 接着挑下一张」这条链要连得上。
        if let id = viewerItemID, displayItems.contains(where: { $0.id == id }) {
            selectOnly(id)
            revealRequestID = id
        }
        viewerItemID = nil
        flushPendingPersistence()
    }

    /// 网格收到这个就把对应格子滚进视野，然后清掉。
    @Published private(set) var revealRequestID: String?

    func consumeRevealRequest() { revealRequestID = nil }

    func showNext() {
        guard let index = currentViewerIndex, index + 1 < displayItems.count else { return }
        openViewer(itemID: displayItems[index + 1].id)
    }

    func showPrevious() {
        guard let index = currentViewerIndex, index > 0 else { return }
        openViewer(itemID: displayItems[index - 1].id)
    }

    // MARK: - 浏览位置

    /// 上次离开时位于顶部的照片，用于恢复滚动位置。
    func restoreTargetItemID() -> String? {
        guard let folderURL,
              persistence.scrollFolderPath == folderURL.path,
              let path = persistence.lastScrollItemPath,
              displayItems.contains(where: { $0.id == path }) else { return nil }
        return path
    }

    func restoreFallbackOffset() -> CGFloat {
        guard let folderURL, persistence.scrollFolderPath == folderURL.path else { return 0 }
        return CGFloat(persistence.lastScrollOffset)
    }

    private var didHandleRestore = false

    /// 恢复浏览位置的动作已经执行过，之后才允许记录新的滚动位置。
    func markRestoreHandled() {
        didHandleRestore = true
        DebugLog.log("restore handled")
    }

    /// 滚动过程中的记录：不发布状态，避免照片墙因滚动而重绘。
    func recordTopItem(_ id: String?) {
        guard didHandleRestore else { return }
        guard phase == .gallery || phase == .scanning else { return }
        guard id != pendingTopItemID else { return }
        pendingTopItemID = id
        schedulePersistenceFlush()
    }

    func recordScrollOffset(_ offset: CGFloat) {
        guard didHandleRestore else { return }
        guard phase == .gallery || phase == .scanning else { return }
        if abs(offset - pendingScrollOffset) < 32 { return }
        pendingScrollOffset = max(0, offset)
        schedulePersistenceFlush()
    }

    private func schedulePersistenceFlush() {
        persistenceTask?.cancel()
        persistenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            self.writePendingPersistence()
        }
    }

    /// 立即落盘（打开查看器、退出 App 时调用）。
    func flushPendingPersistence() {
        persistenceTask?.cancel()
        writePendingPersistence()
    }

    private func writePendingPersistence() {
        guard let folderURL else { return }
        persistence.scrollFolderPath = folderURL.path
        persistence.lastScrollOffset = Double(pendingScrollOffset)
        persistence.lastScrollItemPath = pendingTopItemID
    }

    // MARK: - 其他操作

    func revealInFinder() {
        guard let folderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
    }

    /// 在访达里定位某一张照片。
    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func showBanner(
        _ text: String,
        actionTitle: String? = nil,
        duration: TimeInterval = 6,
        action: (() -> Void)? = nil
    ) {
        let banner = Banner(text: text, actionTitle: actionTitle, action: action)
        self.banner = banner
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, duration) * 1_000_000_000))
            guard let self, !Task.isCancelled, self.banner?.id == banner.id else { return }
            self.banner = nil
        }
    }

    func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
    }
}

/// 显示密度在界面上的名字（Core 层只保留度量，不掺 UI 文案）。
extension MasonryDensity {
    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .large: return "大图"
        }
    }
}

/// 排序依据在界面上的名字。
extension MediaSortKey {
    var title: String {
        switch self {
        case .fileName: return "文件名"
        case .captureTime: return "拍摄时间"
        }
    }
}

/// 排序顺序在界面上的名字。
extension MediaSortOrder {
    var title: String {
        switch self {
        case .ascending: return "升序"
        case .descending: return "降序"
        }
    }
}
