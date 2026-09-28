import SwiftUI
import CoreGraphics
import PhotoBrowserCore

/// CGImage 本身不可变，跨线程只读使用是安全的。
private struct ImageBatch: @unchecked Sendable {
    let images: [CGImage]
}

/// 同上：模板小样跨线程传回主线程。
private struct TemplateThumbnailBatch: @unchecked Sendable {
    let images: [String: CGImage]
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
    /// 1:1 批量被张数上限截断时的说明。
    @Published private(set) var batchLimitNotice: String?
    /// 相框模板选择用的小样，键是模板 id。
    @Published private(set) var templateThumbnails: [String: CGImage] = [:]

    private var sourceCache: [String: CGImage] = [:]
    /// 源图尺寸。比图本身小得多，1:1 批量渲染时把源图放掉也留着它 ——
    /// 「在预览上点一下取色」要靠它把点击位置换算回源图坐标。
    private var sourceSizeCache: [String: CGSize] = [:]
    /// 最近一次真正出图的素材（1:1 排版里可能有几张因为读不出来被跳过）。
    private var renderedMaterials: [MediaItem] = []
    private var renderTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var generation = 0
    /// 当前小样是按哪张素材、哪个留白倍数出的 —— 一样就不用重出。
    private var templateThumbnailKey: String?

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
            if let size = sourceSizeCache[item.id] { return size }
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
            var needed: [MediaItem]
            if kind.inputRule.perInput {
                needed = items
                // 1:1 是「每张各出一张成品」，成品要一直留在内存里等导出 ——
                // 相框的成品还是原图尺寸，几十张就是几个 G。按成品占用掐一个上限。
                let limit = Self.perInputBatchLimit(kind: kind, options: options)
                if needed.count > limit {
                    needed = Array(needed.prefix(limit))
                    self.batchLimitNotice =
                        "一次最多出 \(limit) 张（成品要一直放在内存里等导出），这次用了前 \(limit) 张。"
                } else {
                    self.batchLimitNotice = nil
                }
            } else if let limit = kind.inputRule.maximum {
                needed = Array(items.prefix(limit))
            } else {
                needed = items
            }

            let wantsColor = kind.usesSampledColor
            let maxPixelSize = Self.sourceMaxPixelSize(kind: kind, options: options)
            // 1:1 排版逐块走：读一块 → 规划 → 渲染 → 放掉源图。
            // 全读进来再渲染的话，几百张 4096px 的源图就是几个 G。
            let chunkSize = kind.inputRule.perInput ? Self.perInputChunkSize : needed.count
            var outputs: [CGImage] = []
            var plans: [LayoutPlan] = []
            var renderedItems: [MediaItem] = []
            var autoColor: LayoutColor?
            var unreadable = 0

            for start in stride(from: 0, to: needed.count, by: max(1, chunkSize)) {
                let chunk = Array(needed[start..<min(start + max(1, chunkSize), needed.count)])
                let loaded = await self.loadSources(
                    for: chunk,
                    maxPixelSize: maxPixelSize,
                    cache: !kind.inputRule.perInput)
                guard !Task.isCancelled else { return }
                unreadable += chunk.count - loaded.count

                // 读不出来的素材一律跳过，剩下的够用就继续 —— 一张坏图不该拖累整个排版。
                guard !loaded.isEmpty else { continue }

                let sources = loaded.map(\.image)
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

                let batch = ImageBatch(images: sources)
                let result = await Task.detached(priority: .userInitiated) {
                    () -> ([CGImage], [LayoutPlan], LayoutColor?) in
                    let chunkPlans = Self.makePlans(
                        kind: kind, options: options, sources: batch.images, frameInfos: frameInfos)
                    var images: [CGImage] = []
                    for plan in chunkPlans {
                        if let image = LayoutRenderer.render(plan: plan, sources: batch.images) {
                            images.append(image)
                        }
                    }
                    // 同族色一律以「整张照片的自动取色」为基准，跟当前用的是哪一档无关。
                    let auto = wantsColor ? BlockColorSampler.sample(batch.images[0]) : nil
                    return (images, chunkPlans, auto)
                }.value
                guard !Task.isCancelled, self.generation == current else { return }

                outputs.append(contentsOf: result.0)
                plans.append(contentsOf: Array(result.1.prefix(result.0.count)))
                renderedItems.append(contentsOf: loaded.map(\.item))
                if autoColor == nil { autoColor = result.2 }
            }

            guard !Task.isCancelled, self.generation == current else { return }

            guard renderedItems.count >= kind.inputRule.minimum else {
                self.isRendering = false
                self.isPreparing = false
                self.outputs = []
                self.plans = []
                self.status = renderedItems.isEmpty
                    ? "这些照片都读不出来。"
                    : "有 \(unreadable) 张读不出来，剩下的不够「\(kind.title)」用。"
                return
            }

            self.isRendering = false
            self.isPreparing = false
            self.renderedMaterials = renderedItems
            self.outputs = outputs
            self.plans = plans
            self.autoColor = autoColor
            // 有读不出来的素材就说一声（1:1 排版会跳过它继续出图）。
            if unreadable > 0 {
                self.status = "有 \(unreadable) 张读不出来，这次跳过了。"
            } else if let notice = self.batchLimitNotice {
                self.status = notice
            }
            if self.previewIndex >= self.outputs.count { self.previewIndex = 0 }

            // 相框的模板选择器要 22 张实拍小样 —— 光看模板名选不出东西。
            if kind == .frame { await self.refreshTemplateThumbnails() }
        }
    }

    /// 出相框模板的小样：拿当前素材的一张小图，逐个模板各出一张。
    ///
    /// 源图压到 240px，22 张全出也就几十毫秒。留白倍数变了要重出（模板本身没变，
    /// 所以不用跟着换素材重来）。
    private func refreshTemplateThumbnails() async {
        guard let item = renderedMaterials.first ?? materials.first else {
            templateThumbnails = [:]
            return
        }
        let key = "\(item.id)-\(options.frameMarginScale)"
        guard key != templateThumbnailKey else { return }

        let base = options
        guard let source = await Task.detached(priority: .utility, operation: {
            LayoutImageLoader.load(url: item.url, maxPixelSize: 240)
        }).value else { return }
        guard !Task.isCancelled else { return }

        let details = await MediaMetadataReader.loadDetails(
            url: item.url, kind: item.kind,
            fileSize: item.fileSize, fileDate: item.fileDate)
        let info = FrameInfo(details)
        guard !Task.isCancelled else { return }

        let batch = TemplateThumbnailBatch(images: await Task.detached(priority: .utility) {
            var out: [String: CGImage] = [:]
            for template in FrameTemplate.builtIn {
                var perTemplate = base
                perTemplate.frameTemplateID = template.id
                perTemplate.frameInfo = info
                guard let plan = LayoutPlanner.plan(
                        kind: .frame, options: perTemplate, sources: [source]),
                      let image = LayoutRenderer.render(plan: plan, sources: [source])
                else { continue }
                out[template.id] = image
            }
            return out
        }.value)
        guard !Task.isCancelled else { return }
        templateThumbnailKey = key
        templateThumbnails = batch.images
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

    // MARK: - 1:1 批量的内存账

    /// 一次 1:1 批量最多同时留多少张成品。
    ///
    /// 成品要一直留在内存里（预览条要缩略图、导出要原图），所以张数乘以单张大小就是常驻内存。
    /// 相框是原图尺寸的成品，一张 24MP 的相框就接近 100MB —— 不设上限的话
    /// 选中几十张就会把内存吃光。这里按 1.5GB 的成品预算折算张数。
    static let perInputMemoryBudgetBytes = 1_500_000_000

    static func perInputBatchLimit(kind: LayoutKind, options: LayoutOptions) -> Int {
        guard kind.inputRule.perInput else { return Int.max }
        let bytes = estimatedOutputBytes(kind: kind, options: options)
        guard bytes > 0 else { return 64 }
        return max(1, min(120, perInputMemoryBudgetBytes / bytes))
    }

    /// 单张成品大概占多少字节。相框的成品是「照片 + 留白」，所以按源图的解码上限估。
    static func estimatedOutputBytes(kind: LayoutKind, options: LayoutOptions) -> Int {
        let long: CGFloat
        if kind == .frame {
            long = CGFloat(LayoutImageLoader.defaultMaxPixelSize)
        } else if let size = options.ratio.pixelSize ?? options.canvas {
            long = max(size.width, size.height)
        } else {
            long = layoutAutoCanvasLongEdge
        }
        let scale = options.canvasScale.multiplier
        // 按 3:2 估，够接近了。
        let width = long * scale
        return Int(width * width / 1.5 * 4)
    }

    /// 1:1 逐块处理，一块几张。小一点峰值低，大一点少几次来回。
    static let perInputChunkSize = 4

    /// 源图解码的长边上限。
    ///
    /// 相框的成品就是原图尺寸，源图得按原分辨率解；别的排版的画布最大 1920（2× 时 3840），
    /// 按 4096 解出来纯属浪费 —— 一张 4096px 的图就是 45MB。
    static func sourceMaxPixelSize(kind: LayoutKind, options: LayoutOptions) -> Int {
        if kind == .frame { return LayoutImageLoader.defaultMaxPixelSize }
        let long = (options.ratio.pixelSize ?? options.canvas).map { max($0.width, $0.height) }
            ?? layoutAutoCanvasLongEdge
        let scaled = Int((long * options.canvasScale.multiplier).rounded())
        // 留一点余量给 cover 裁切。
        return min(LayoutImageLoader.defaultMaxPixelSize, max(1024, Int(Double(scaled) * 1.15)))
    }

    /// 读一批素材。`cache` 为 false 时只记尺寸，不留图 ——
    /// 1:1 批量的成品已经占了内存，源图再留一份就是双份。
    private func loadSources(
        for items: [MediaItem],
        maxPixelSize: Int = LayoutImageLoader.defaultMaxPixelSize,
        cache: Bool = true
    ) async -> [(item: MediaItem, image: CGImage)] {
        var loaded = [CGImage?](repeating: nil, count: items.count)
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (index, item) in items.enumerated() {
                if let cached = sourceCache[item.id] {
                    loaded[index] = cached
                    continue
                }
                group.addTask {
                    (index, LayoutImageLoader.load(url: item.url, maxPixelSize: maxPixelSize))
                }
            }
            for await (index, image) in group {
                loaded[index] = image
                guard let image, items.indices.contains(index) else { continue }
                sourceSizeCache[items[index].id] = CGSize(width: image.width, height: image.height)
                if cache {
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
