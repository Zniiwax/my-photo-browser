import SwiftUI
import CoreGraphics
import PhotoBrowserCore

/// CGImage 本身不可变，跨线程只读使用是安全的。
private struct ImageBatch: @unchecked Sendable {
    let images: [CGImage]
}

/// 排版面板的状态：素材、参数、渲染与导出。
@MainActor
final class LayoutStudioModel: ObservableObject {

    /// 素材。数组顺序就是入参顺序 —— 第 1 张在某些排版里是底图 / 大图。
    @Published var materials: [MediaItem]
    @Published var kind: LayoutKind
    @Published var options: LayoutOptions

    @Published private(set) var outputs: [CGImage] = []
    @Published private(set) var plans: [LayoutPlan] = []
    @Published private(set) var previewIndex = 0
    @Published private(set) var isRendering = false
    @Published private(set) var isPreparing = true
    @Published var status: String?
    /// 最近一次导出的成品（批量导出时是全部）。
    @Published private(set) var lastExportURLs: [URL] = []
    /// 自动取色的结果（整张照片、不带区域）。用来生成同族色。
    @Published private(set) var autoColor: LayoutColor?
    /// 是否处于「在预览上点一下取色」的模式。
    @Published private(set) var isPickingColor = false

    private var sourceCache: [String: CGImage] = [:]
    /// 最近一次真正出图的素材（1:1 排版里可能有几张因为读不出来被跳过）。
    private var renderedMaterials: [MediaItem] = []
    private var renderTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var generation = 0

    init(items: [MediaItem], kind: LayoutKind) {
        self.materials = items
        self.kind = kind
        self.options = LayoutOptions.defaults(for: kind)
    }

    // MARK: - 派生

    var rule: LayoutInputRule { kind.inputRule }

    /// 当前素材够不够这个排版。
    var canRender: Bool { rule.canSelect(count: materials.count) }

    /// 还差几张。
    var shortfall: Int { rule.shortfall(count: materials.count) }

    func canSelect(_ kind: LayoutKind) -> Bool {
        kind.inputRule.canSelect(count: materials.count)
    }

    /// 这次会出几张成品。读不出来的素材会被跳过，所以以实际渲染结果为准 ——
    /// 否则按钮上写着「导出 34 张」，实际只写出 32 个文件。
    var outputCount: Int { outputs.count }

    var currentPlan: LayoutPlan? {
        plans.indices.contains(previewIndex) ? plans[previewIndex] : nil
    }

    var preview: CGImage? {
        outputs.indices.contains(previewIndex) ? outputs[previewIndex] : nil
    }

    var notes: [LayoutNoteKind] { currentPlan?.notes ?? [] }

    /// 数量检查：低于推荐值不是错误，只是会走兜底。
    var countSummary: String {
        let selected = materials.count
        let rule = self.rule
        // 1:1 排版（色块 + 单图、内缩单图）：一张进一张出，多选就是批量。
        if rule.perInput {
            return selected == 1
                ? "已选 1 张 · 用这一张出一张"
                : "已选 \(selected) 张 · 每张各出一张，共 \(selected) 张"
        }
        if shortfall > 0 {
            return "已选 \(selected) 张 · 这个排版需要至少 \(rule.minimum) 张，还差 \(shortfall) 张"
        }
        var text = "已选 \(selected) 张"
        if let maximum = rule.maximum, selected > maximum {
            text += " · 这个排版最多用 \(maximum) 张"
        } else if selected < rule.recommended {
            text += " · 推荐 \(rule.recommended) 张"
        }
        return text
    }

    // MARK: - 交互

    func select(_ kind: LayoutKind) {
        guard kind != self.kind else { return }

        // 01 / 02 / 04 的色块语义相同（一块取自照片的色），切过去时保留用户设的颜色，
        // 否则「刚调好的色怎么没了」。
        let carriedColor = options.fixedColor
        let carriedRegion = options.sampleRegion

        self.kind = kind
        self.options = LayoutOptions.defaults(for: kind)
        if kind.usesSampledColor {
            self.options.fixedColor = carriedColor
            self.options.sampleRegion = carriedRegion
        }
        isPickingColor = false
        previewIndex = 0
        render()
    }

    func setRatio(_ ratio: LayoutOptions.Ratio) {
        guard options.ratio != ratio else { return }
        options.ratio = ratio
        render()
    }

    func setScale(_ scale: LayoutOptions.CanvasScale) {
        guard options.canvasScale != scale else { return }
        options.canvasScale = scale
        render()
    }

    func setFrameTemplate(_ id: String) {
        guard options.frameTemplateID != id else { return }
        options.frameTemplateID = id
        render()
    }

    /// 当前成品的像素尺寸（画布比例 × 尺寸档），用于界面上直接显示。
    var canvasSizeText: String? {
        guard let size = currentPlan?.canvasSize else { return nil }
        return "\(Int(size.width))×\(Int(size.height))"
    }

    func toggleInsetRatio() {
        setRatio(options.ratio == .auto ? .r3x4 : .auto)
    }

    /// 「换一版」：换随机种子，换一种摆法。
    func shuffle() {
        options.seed = options.seed &+ 1
        render()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        materials.move(fromOffsets: source, toOffset: destination)
        render()
    }

    func moveUp(_ position: Int) {
        guard position > 0, position < materials.count else { return }
        materials.swapAt(position - 1, position)
        render()
    }

    func moveDown(_ position: Int) {
        guard position >= 0, position + 1 < materials.count else { return }
        materials.swapAt(position, position + 1)
        render()
    }

    // MARK: - 增删素材

    func removeMaterial(_ id: String) {
        guard materials.count > 1 else { return }
        materials.removeAll { $0.id == id }
        previewIndex = 0
        render()
    }

    /// 加入素材，已经在里面的跳过。
    func addMaterials(_ items: [MediaItem]) {
        let existing = Set(materials.map(\.id))
        let fresh = items.filter { !existing.contains($0.id) }
        guard !fresh.isEmpty else { return }
        materials.append(contentsOf: fresh)
        render()
    }

    func selectPreview(_ index: Int) {
        guard outputs.indices.contains(index) else { return }
        previewIndex = index
    }

    // MARK: - 渲染

    // MARK: 颜色

    /// 当前排版的色块叫什么；没有取色块的排版返回 nil。
    var colorRoleTitle: String? {
        switch kind {
        case .colorBlockSingle: return "色块颜色"
        case .insetPhoto: return "底色"
        case .threeBand: return "色带颜色"
        case .scatterCollage, .filmstrip, .frame: return nil
        }
    }

    /// 当前成品实际用的颜色（取色结果也在里面）。
    var currentColor: LayoutColor? {
        guard let plan = currentPlan else { return nil }
        for key in ["block_color", "bg_color", "band_color"] {
            if let color = plan.colors[key] { return color }
        }
        return nil
    }

    /// 这一行右侧的状态说明。
    var colorStateLabel: String {
        if options.fixedColor != nil { return "已指定" }
        if options.sampleRegion != nil { return "取色点" }
        return "自动"
    }

    var isColorCustomized: Bool {
        options.fixedColor != nil || options.sampleRegion != nil
    }

    func useAutomaticColor() {
        options.fixedColor = nil
        options.sampleRegion = nil
        isPickingColor = false
        render()
    }

    func setFixedColor(_ color: LayoutColor) {
        options.fixedColor = color
        options.sampleRegion = nil
        isPickingColor = false
        render()
    }

    func beginPickingColor() {
        isPickingColor = true
        status = nil
    }

    func cancelPickingColor() {
        isPickingColor = false
    }

    func notePickMissed() {
        status = "点在照片上才能取色。"
    }

    /// 在预览上点了一下：换算成「从源图的哪一块取色」。
    func pickColor(atCanvasPoint point: CGPoint) {
        guard isPickingColor, let plan = currentPlan else { return }
        guard let region = plan.colorSampleRegion(
            atCanvasPoint: point,
            sourceSizes: sourceSizes(forPlanAt: previewIndex)) else {
            notePickMissed()
            return
        }
        // 取色仍然是「自动取色」，只是把区域缩到点击点附近的一小块 ——
        // 这样点在有细节的地方也不会被单个像素的噪点带偏。
        options.fixedColor = nil
        options.sampleRegion = region
        isPickingColor = false
        render()
    }

    /// 当前这一份成品的源图尺寸，顺序与 plan 里的 `source.index` 对齐。
    private func sourceSizes(forPlanAt index: Int) -> [CGSize] {
        let items = kind.inputRule.perInput
            ? (renderedMaterials.indices.contains(index) ? [renderedMaterials[index]] : [])
            : renderedMaterials
        return items.map { item in
            guard let image = sourceCache[item.id] else { return .zero }
            return CGSize(width: image.width, height: image.height)
        }
    }

    // MARK: 渲染

    /// 拖滑块时用：等手停下来再算，避免每一帧都重渲染。
    func scheduleRender(delay: Duration = .milliseconds(120)) {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.render()
        }
    }

    func render() {
        renderTask?.cancel()
        generation += 1
        let current = generation

        // 素材不够这个排版：不出图，等用户补素材。
        guard canRender else {
            isRendering = false
            isPreparing = false
            outputs = []
            plans = []
            previewIndex = 0
            status = nil
            return
        }

        isRendering = true
        status = nil

        let kind = self.kind
        let options = self.options
        let items = self.materials

        renderTask = Task { [weak self] in
            guard let self else { return }
            // 只加载这次真正会用到的素材。N:1 排版最多用前 N 张（拼贴是 7 张），
            // 全选几百张时把全部读进来会直接把内存撑爆。
            let needed: [MediaItem]
            if kind.inputRule.perInput {
                needed = items
            } else if let limit = kind.inputRule.maximum {
                needed = Array(items.prefix(limit))
            } else {
                needed = items
            }

            let loaded = await self.loadSources(for: needed)
            guard !Task.isCancelled else { return }

            // 读不出来的素材一律跳过，剩下的够用就继续 —— 一张坏图不该拖累整个排版。
            // 只有剩下的不够这个排版用（N:1 有下限）时才停下，让人先去处理。
            let remaining = loaded.count
            if remaining < kind.inputRule.minimum {
                self.isRendering = false
                self.isPreparing = false
                self.outputs = []
                self.plans = []
                self.status = remaining == 0
                    ? "这些照片都读不出来。"
                    : "有 \(items.count - remaining) 张读不出来，剩下的不够「\(kind.title)」用。"
                return
            }

            let sources = loaded.map(\.image)
            guard !sources.isEmpty else {
                self.isRendering = false
                self.isPreparing = false
                self.outputs = []
                self.plans = []
                self.status = "这些照片都读不出来。"
                return
            }
            self.renderedMaterials = loaded.map(\.item)

            let batch = ImageBatch(images: sources)
            let wantsColor = kind.usesSampledColor

            // 相框要逐张的拍摄信息 —— 每张各出一个相框，用的当然是各自的 EXIF。
            var frameInfos: [FrameInfo?] = Array(repeating: nil, count: sources.count)
            if kind == .frame {
                for (index, entry) in loaded.enumerated() {
                    let details = await MediaMetadataReader.loadDetails(
                        url: entry.item.url,
                        kind: entry.item.kind,
                        fileSize: entry.item.fileSize,
                        fileDate: entry.item.fileDate)
                    frameInfos[index] = FrameInfo(details)
                }
                guard !Task.isCancelled else { return }
            }

            let result = await Task.detached(priority: .userInitiated) {
                () -> ([CGImage], [LayoutPlan], LayoutColor?) in
                let plans = Self.makePlans(
                    kind: kind, options: options, sources: batch.images, frameInfos: frameInfos)
                var images: [CGImage] = []
                for plan in plans {
                    if let image = LayoutRenderer.render(plan: plan, sources: batch.images) {
                        images.append(image)
                    }
                }
                // 同族色一律以「整张照片的自动取色」为基准，跟当前用的是哪一档无关。
                let auto = wantsColor ? BlockColorSampler.sample(batch.images[0]) : nil
                return (images, plans, auto)
            }.value

            guard !Task.isCancelled, self.generation == current else { return }
            self.isRendering = false
            self.isPreparing = false
            self.outputs = result.0
            self.plans = Array(result.1.prefix(result.0.count))
            self.autoColor = result.2
            // 有读不出来的素材就说一声（1:1 排版会跳过它继续出图）。
            if loaded.count < needed.count {
                self.status = "有 \(needed.count - loaded.count) 张读不出来，这次跳过了。"
            }
            if self.previewIndex >= self.outputs.count { self.previewIndex = 0 }
        }
    }

    /// 1:1 排版每张各出一份计划；N:1 排版整组出一份。
    nonisolated private static func makePlans(
        kind: LayoutKind,
        options: LayoutOptions,
        sources: [CGImage],
        frameInfos: [FrameInfo?]
    ) -> [LayoutPlan] {
        if kind.inputRule.perInput {
            return sources.enumerated().compactMap { index, image in
                var perSource = options
                perSource.frameInfo = frameInfos.indices.contains(index) ? frameInfos[index] : nil
                return LayoutPlanner.plan(kind: kind, options: perSource, sources: [image])
            }
        }
        return LayoutPlanner.plan(kind: kind, options: options, sources: sources).map { [$0] } ?? []
    }

    private func loadSources(for items: [MediaItem]) async -> [(item: MediaItem, image: CGImage)] {
        var loaded = [CGImage?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (index, item) in items.enumerated() {
                if let cached = sourceCache[item.id] {
                    loaded[index] = cached
                    continue
                }
                group.addTask {
                    (index, LayoutImageLoader.load(url: item.url))
                }
            }
            for await (index, image) in group {
                loaded[index] = image
                if let image, items.indices.contains(index) {
                    sourceCache[items[index].id] = image
                }
            }
        }
        return zip(items, loaded).compactMap { item, image in
            guard let image else { return nil }
            return (item, image)
        }
    }

    // MARK: - 导出

    var exportDirectory: URL { ExportDirectory.suggested }

    func export() {
        guard !outputs.isEmpty else {
            status = "还没有可以导出的成品。"
            return
        }
        do {
            var written: [URL] = []
            for (index, image) in outputs.enumerated() {
                let number = outputs.count > 1 ? index + 1 : nil
                written.append(try LayoutExporter.write(
                    image,
                    into: exportDirectory,
                    name: kind.title,
                    index: number))
            }
            lastExportURLs = written
            status = written.count == 1
                ? "已导出 \(written[0].lastPathComponent)"
                : "已导出 \(written.count) 张到「\(exportDirectory.lastPathComponent)」"
        } catch {
            status = "导出失败：\(error.localizedDescription)"
        }
    }

    func revealExport() {
        switch ExportReveal.target(files: lastExportURLs, directory: exportDirectory) {
        case .selectFile(let url), .openDirectory(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .missing(let path):
            status = "导出目录已经不在了：\(path)"
        }
    }
}
