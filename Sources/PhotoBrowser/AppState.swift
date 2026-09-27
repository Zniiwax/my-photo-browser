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

    enum SortMode: String, CaseIterable, Identifiable {
        case fileName
        case captureTime

        var id: String { rawValue }
        var title: String {
            switch self {
            case .fileName: return "文件名"
            case .captureTime: return "拍摄时间"
            }
        }
    }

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

    @Published var sortMode: SortMode {
        didSet {
            guard sortMode != oldValue else { return }
            persistence.sortMode = sortMode.rawValue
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

    // MARK: - 内部

    let persistence: AppPersistence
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

    // MARK: - 初始化

    init(persistence: AppPersistence = .shared) {
        self.persistence = persistence
        self.showVideos = persistence.showVideos
        self.sortMode = SortMode(rawValue: persistence.sortMode) ?? .fileName
        self.density = MasonryDensity(rawValue: persistence.galleryDensity) ?? .standard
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
        guard !items.isEmpty else { return }
        for item in items {
            indexByID[item.id] = allItems.count
            allItems.append(item)
            counts.add(item.kind)
        }
        rebuildDisplay(applySort: false)
        resolveMetadata(for: items)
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
        if applySort && sortMode == .captureTime {
            items = items.sorted { lhs, rhs in
                if lhs.sortDate == rhs.sortDate {
                    return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
                }
                return lhs.sortDate < rhs.sortDate
            }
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

    func showBanner(_ text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let banner = Banner(text: text, actionTitle: actionTitle, action: action)
        self.banner = banner
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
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
