import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import PhotoBrowserCore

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
    @Published private(set) var folderURL: URL?
    @Published private(set) var counts = MediaCounts()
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
    @Published private(set) var recentFolderAvailable = false

    @Published var showVideos: Bool {
        didSet {
            guard showVideos != oldValue else { return }
            persistence.showVideos = showVideos
            rebuildDisplay(applySort: true)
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
            rebuildDisplay(applySort: true)
        }
    }

    /// 升序 / 降序。对「文件名」和「拍摄时间」都生效。
    @Published var sortOrder: MediaSortOrder {
        didSet {
            guard sortOrder != oldValue else { return }
            persistence.sortOrder = sortOrder.rawValue
            rebuildDisplay(applySort: true)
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
    private var didStartSecurityScope = false
    private var pendingTopItemID: String?
    private var pendingScrollOffset: CGFloat = 0
    private var didLaunch = false
    /// 已经移入废纸篓的路径：挡住扫描过程中迟到的批次，避免删掉的照片又冒出来。
    private var trashedIDs: Set<String> = []
    private var lastTrash: TrashUndo?
    private var selectionAnchorID: String?

    // MARK: - 初始化

    init(persistence: AppPersistence = .shared) {
        self.persistence = persistence
        self.showVideos = persistence.showVideos
        self.sortMode = SortMode(rawValue: persistence.sortMode) ?? .fileName
        self.sortOrder = MediaSortOrder(rawValue: persistence.sortOrder) ?? .ascending
        self.density = MasonryDensity(rawValue: persistence.galleryDensity) ?? .standard
        self.deletePairedRawJPEG = persistence.deletePairedRawJPEG
        self.appearance = AppearanceMode(rawValue: persistence.appearanceMode) ?? .system
        self.recentFolderName = persistence.recentFolderName
        self.recentFolderAvailable = persistence.resolvedRecentFolder() != nil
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
    }

    // MARK: - 打开 / 关闭文件夹

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "选择"
        panel.message = "选择包含照片或视频的文件夹"
        if let folderURL { panel.directoryURL = folderURL }
        if panel.runModal() == .OK, let url = panel.url {
            openFolder(url)
        }
    }

    func openRecentFolder() {
        guard let url = persistence.resolvedRecentFolder() else {
            recentFolderAvailable = false
            showBanner("上次的文件夹已经不可用，请重新选择。")
            return
        }
        openFolder(url)
    }

    func openFolder(_ url: URL) {
        let folder = url.standardizedFileURL

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            showBanner("打不开这个文件夹，它可能已经被移动或删除。")
            return
        }

        stopCurrentScan()
        if didStartSecurityScope, let previous = folderURL {
            previous.stopAccessingSecurityScopedResource()
            didStartSecurityScope = false
        }
        didStartSecurityScope = folder.startAccessingSecurityScopedResource()

        folderURL = folder
        allItems = []
        displayItems = []
        indexByID = [:]
        counts = MediaCounts()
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
        phase = .scanning
        isScanning = true
        scanGeneration += 1

        persistence.store(folder: folder)
        recentFolderName = folder.lastPathComponent
        recentFolderAvailable = true
        DebugLog.log("openFolder \(folder.path)")

        let generation = scanGeneration
        let scanner = MediaScanner(includeVideos: showVideos, batchSize: 48)
        scanTask = Task { [weak self] in
            for await event in scanner.scan(folder: folder) {
                guard let self else { return }
                if Task.isCancelled { break }
                self.handle(event, generation: generation)
            }
        }
    }

    func rescan() {
        guard let folderURL else { return }
        openFolder(folderURL)
    }

    func closeFolder() {
        stopCurrentScan()
        if didStartSecurityScope, let previous = folderURL {
            previous.stopAccessingSecurityScopedResource()
            didStartSecurityScope = false
        }
        folderURL = nil
        allItems = []
        displayItems = []
        indexByID = [:]
        counts = MediaCounts()
        issueCount = 0
        viewerItemID = nil
        selectedIDs = []
        selectedOrder = []
        selectionAnchorID = nil
        trashedIDs = []
        lastTrash = nil
        isScanning = false
        phase = .empty
    }

    private func stopCurrentScan() {
        scanTask?.cancel()
        scanTask = nil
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
        case .finished(let summary):
            finish(summary)
        }
    }

    private func append(_ items: [MediaItem]) {
        // 扫描期间被删掉的文件可能还在后续批次里，这里挡掉。
        let fresh = trashedIDs.isEmpty ? items : items.filter { !trashedIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        for item in fresh {
            indexByID[item.id] = allItems.count
            allItems.append(item)
            counts.add(item.kind)
        }
        rebuildDisplay(applySort: false)
        resolveMetadata(for: fresh)
    }

    private func finish(_ summary: ScanSummary) {
        isScanning = false
        rebuildDisplay(applySort: true)
        if allItems.isEmpty {
            phase = .emptyFolder
        } else {
            phase = .gallery
        }
        if summary.issueCount > 0 {
            showBanner("有 \(summary.issueCount) 个文件或子文件夹无法读取，已跳过。")
        }
    }

    /// 在扫描过程中只过滤不排序，避免照片墙在扫描期间不断重排。
    private func rebuildDisplay(applySort: Bool) {
        var items = showVideos ? allItems : allItems.filter { !$0.kind.isVideo }
        if applySort {
            items = MediaSorting.sorted(items, by: sortMode, order: sortOrder)
        }
        // 注意：MediaItem 只按 id 判等，因此这里不能做去重判断，
        // 否则解析出尺寸 / 时长后 UI 不会刷新。
        displayItems = items
    }

    // MARK: - 元数据（渐进解析，不阻塞 UI）

    private func resolveMetadata(for batch: [MediaItem]) {
        let entries = batch.map { (id: $0.id, url: $0.url, kind: $0.kind) }
        let generation = scanGeneration

        let task = Task { [weak self] in
            let results = await Self.resolveMetadata(entries: entries)
            guard let self, !Task.isCancelled, generation == self.scanGeneration else { return }
            self.applyMetadata(results)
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
        rebuildDisplay(applySort: !isScanning)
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

    /// 调整选中项的顺序（排版里的素材列表拖拽 / 上下移动）。
    func moveSelection(fromOffsets source: IndexSet, toOffset destination: Int) {
        selectedOrder.move(fromOffsets: source, toOffset: destination)
    }

    /// 普通点击打开查看器并清空选择；⌘ 点击加减单项；⇧ 点击按当前顺序连选。
    func handleCellTap(itemID: String, command: Bool, shift: Bool) {
        if command {
            toggleSelection(itemID)
            return
        }
        if shift, let anchor = selectionAnchorID ?? selectedIDs.first {
            selectRange(from: anchor, to: itemID)
            return
        }
        clearSelection()
        openViewer(itemID: itemID)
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
        reindex()
        for entry in removedEntries { counts.remove(entry.item.kind) }
        trashedIDs.formUnion(removedIDs)
        for result in succeeded { evictCaches(for: result.originalURL) }

        selectedIDs.subtract(removedIDs)
        selectedOrder.removeAll { removedIDs.contains($0) }
        if let anchor = selectionAnchorID, removedIDs.contains(anchor) { selectionAnchorID = nil }

        rebuildDisplay(applySort: false)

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
            counts.add(entry.item.kind)
            trashedIDs.remove(entry.item.id)
        }
        reindex()
        rebuildDisplay(applySort: false)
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
        viewerItemID = nil
    }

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
