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

/// 同上：贴纸素材跨线程传递（抠好的图）。
private struct StickerBatch: @unchecked Sendable {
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
    /// 当前这一张的预览图。拖滑杆时用它 —— 只出这一张、源图也小一号，
    /// 所以能跟着手走；停下来之后 `render()` 会把它换成全分辨率的。
    @Published private(set) var previewImage: CGImage?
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
    /// 手写贴纸：抠好之后的图（黑色预乘 + alpha）。
    @Published private(set) var stickerImage: CGImage?
    /// 贴纸素材的文件名，只在界面上显示。
    @Published private(set) var stickerName: String?
    /// 选素材 / 抠图过程中的提示。
    @Published private(set) var stickerStatus: String?
    /// 贴纸压住了机型那行或者品牌标志 —— 界面上给一句提示。
    @Published private(set) var stickerWarning: String?

    private var sourceCache: [String: CGImage] = [:]
    /// 源图尺寸。比图本身小得多，1:1 批量渲染时把源图放掉也留着它 ——
    /// 「在预览上点一下取色」要靠它把点击位置换算回源图坐标。
    private var sourceSizeCache: [String: CGSize] = [:]
    /// 预览专用的小图缓存（长边 1920）。和批量渲染那份分开，免得把批量那笔内存账搞乱。
    private var previewSourceCache: [String: CGImage] = [:]
    /// 逐张的拍摄信息缓存。相框每次重渲染都要用它，不能每次都去读文件头。
    private var frameInfoCache: [String: FrameInfo] = [:]
    /// 最近一次真正出图的素材（1:1 排版里可能有几张因为读不出来被跳过）。
    private var renderedMaterials: [MediaItem] = []
    private var renderTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    /// 参数改完正在等防抖出成品。导出要等它，不然会导到上一版。
    private var isDebouncing = false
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
        previewImage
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
        // 贴纸只有相框用得上；换来换去时也得留着，不然切一下排版就白贴了。
        let carriedSticker = options.sticker

        self.kind = kind
        self.options = LayoutOptions.defaults(for: kind)
        if kind.usesSampledColor {
            self.options.fixedColor = carriedColor
            self.options.sampleRegion = carriedRegion
        }
        self.options.sticker = carriedSticker
        isPickingColor = false
        previewIndex = 0
        render()
    }

    // MARK: - 手写贴纸

    /// 选一张「白底黑字」的手写图：读进来 → 本地抠图 → 摆进相框。
    ///
    /// 全程本地，不联网。抠图那一步在后台线程，一张 1500×500 的图大约三四百毫秒。
    func chooseSticker(url: URL) {
        stickerStatus = "正在抠图…"
        Task {
            let matted: CGImage? = await Task.detached(priority: .userInitiated) {
                guard let image = LayoutImageLoader.load(url: url, maxPixelSize: 4096) else { return nil }
                return HandwritingMatte.matte(image)
            }.value
            guard let matted else {
                stickerStatus = "这张图里没找到墨迹 —— 需要白底黑字的手写图。"
                return
            }
            let aspect = HandwritingMatte.aspect(of: matted)
            stickerImage = matted
            stickerName = url.lastPathComponent
            stickerStatus = nil
            var sticker = options.sticker ?? LayoutSticker(
                id: url.path, aspect: aspect,
                anchor: .bottom(.end, .center, inset: 0.055),
                size: 0.055, tint: .frameInk)
            sticker.id = url.path
            sticker.aspect = aspect
            options.sticker = sticker
        }
    }

    func removeSticker() {
        stickerImage = nil
        stickerName = nil
        stickerStatus = nil
        options.sticker = nil
    }

    func setStickerAnchor(_ anchor: FrameAnchor) {
        guard options.sticker != nil else { return }
        options.sticker?.anchor = anchor
    }

    func setStickerSize(_ size: CGFloat) {
        guard options.sticker != nil else { return }
        options.sticker?.size = size
    }

    func setStickerTint(_ color: LayoutColor) {
        guard options.sticker != nil else { return }
        options.sticker?.tint = color
    }

    func setStickerOpacity(_ opacity: CGFloat) {
        guard options.sticker != nil else { return }
        options.sticker?.opacity = opacity
    }

    /// 选素材用的文件面板。只要图片。
    func chooseStickerFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "选择"
        panel.message = "选一张白底黑字的手写图（照片、扫描、截图都行）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        chooseSticker(url: url)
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
        previewImage = outputs[index]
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

    /// 参数变了：**先立刻出一张便宜的预览**，再等手停下来出全分辨率的成品。
    ///
    /// 之前只做防抖，等于「拖的时候什么都不动，松手后才变」—— 看着就是卡。
    /// 而每次参数改动都出全分辨率也不现实：相框的画布是「照片 + 留白」，
    /// 一张 24MP 的照片就是 6500×4400 的画布（114MB 位图），一次要几百毫秒。
    func scheduleRender(delay: Duration = .milliseconds(220)) {
        renderPreviewNow()
        debounceTask?.cancel()
        isDebouncing = true
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.isDebouncing = false
            self?.render()
        }
    }

    /// 即时预览：只出当前这一张，源图压到长边 1920。
    ///
    /// 所有排版的几何都是相对值（相框按「照片短边 × 1.5」算），所以小画布的构图和大画布
    /// **完全一致**，只是分辨率低。这样一次预览只要几十毫秒，能跟着滑杆走。
    private func renderPreviewNow() {
        previewTask?.cancel()
        guard canRender else { return }

        let kind = self.kind
        let options = self.options
        let index = previewIndex
        let perInput = kind.inputRule.perInput
        let items = perInput
            ? (materials.indices.contains(index) ? [materials[index]] : [])
            : Array(materials.prefix(kind.inputRule.maximum ?? materials.count))
        guard !items.isEmpty else { return }

        previewTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.loadPreviewSources(for: items)
            guard !Task.isCancelled, !loaded.isEmpty else { return }
            let infos = await self.frameInfos(for: loaded.map(\.item))
            guard !Task.isCancelled else { return }

            let stickerBatch: StickerBatch = {
                guard let choice = options.sticker, let image = self.stickerImage else {
                    return StickerBatch(images: [:])
                }
                return StickerBatch(images: [choice.id: image])
            }()
            let images = loaded.map(\.image)
            let started = Date()
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let plans = Self.makePlans(kind: kind, options: options, sources: images, frameInfos: infos)
                guard let plan = plans.first else { return nil }
                return LayoutRenderer.render(plan: plan, sources: images, stickers: stickerBatch.images)
            }.value
            guard !Task.isCancelled else { return }
            self.previewImage = image
            DebugLog.log("即时预览：\(image.map { "\($0.width)×\($0.height)" } ?? "失败")"
                + " 用时 \(Int(Date().timeIntervalSince(started) * 1000))ms")
        }
    }

    /// 预览用的素材：小一号解码，并且单独缓存 —— 不动批量渲染那份内存账。
    private func loadPreviewSources(
        for items: [MediaItem]
    ) async -> [(item: MediaItem, image: CGImage)] {
        var loaded: [(item: MediaItem, image: CGImage)] = []
        for item in items {
            if let cached = previewSourceCache[item.id] {
                loaded.append((item, cached))
                continue
            }
            // 在 actor 内先取值，别让 detached 闭包去碰主 actor 隔离的静态属性。
            let maxPixelSize = Self.previewSourceMaxPixelSize
            let image = await Task.detached(priority: .userInitiated) {
                LayoutImageLoader.load(url: item.url, maxPixelSize: maxPixelSize)
            }.value
            guard let image else { continue }
            previewSourceCache[item.id] = image
            if previewSourceCache.count > 8 {
                previewSourceCache.removeValue(forKey: previewSourceCache.keys.first!)
            }
            loaded.append((item, image))
        }
        return loaded
    }

    /// 这一张的拍摄信息（相框要用）。按 id 缓存，拖滑杆时不重复读 EXIF。
    private func frameInfos(for items: [MediaItem]) async -> [FrameInfo?] {
        var result: [FrameInfo?] = []
        for item in items {
            if let cached = frameInfoCache[item.id] {
                result.append(cached)
                continue
            }
            let details = await MediaMetadataReader.loadDetails(
                url: item.url, kind: item.kind,
                fileSize: item.fileSize, fileDate: item.fileDate)
            let info = FrameInfo(details)
            frameInfoCache[item.id] = info
            result.append(info)
        }
        return result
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
            let renderStarted = Date()
            // 贴纸素材跟着每一块一起传给渲染层：plan 里只有位置，像素由调用方递进去。
            let stickerBatch: StickerBatch = {
                guard let choice = options.sticker, let image = self.stickerImage else {
                    return StickerBatch(images: [:])
                }
                return StickerBatch(images: [choice.id: image])
            }()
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
                        if let image = LayoutRenderer.render(
                            plan: plan, sources: batch.images, stickers: stickerBatch.images) {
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
            DebugLog.log("全分辨率成品：\(outputs.count) 张，"
                + "头一张 \(outputs.first.map { "\($0.width)×\($0.height)" } ?? "—")，"
                + "用时 \(Int(Date().timeIntervalSince(renderStarted) * 1000))ms")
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
            // 成品出来了，预览换成全分辨率的那一张。
            self.previewImage = self.outputs.indices.contains(self.previewIndex)
                ? self.outputs[self.previewIndex]
                : nil

            // 贴纸压在别的东西上，靠眼睛看容易漏（尤其是压在照片上那种）。
            // 体检本来就有这条，这里把它接到界面上。
            self.stickerWarning = nil
            if kind == .frame, options.sticker != nil, let plan = self.plans.first,
               let template = FrameTemplate.template(
                   id: options.frameTemplateID ?? FrameTemplate.builtIn[0].id) {
                let overlap = FrameAudit
                    .issues(template: template, plan: plan)
                    .first { $0.kind == .overlappingSticker }
                if overlap != nil {
                    self.stickerWarning = "贴纸压住了机型文字或品牌标志 —— 换个位置，或者把它缩小一点。"
                }
            }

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
        let key = "\(item.id)-\(options.frameMarginScale)-\(options.sticker?.id ?? "-")"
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

        let stickerBatch: StickerBatch = {
            guard let choice = base.sticker, let image = stickerImage else {
                return StickerBatch(images: [:])
            }
            return StickerBatch(images: [choice.id: image])
        }()
        let batch = TemplateThumbnailBatch(images: await Task.detached(priority: .utility) {
            var out: [String: CGImage] = [:]
            for template in FrameTemplate.builtIn {
                var perTemplate = base
                perTemplate.frameTemplateID = template.id
                perTemplate.frameInfo = info
                guard let plan = LayoutPlanner.plan(
                        kind: .frame, options: perTemplate, sources: [source]),
                      let image = LayoutRenderer.render(
                        plan: plan, sources: [source], stickers: stickerBatch.images)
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

    /// 即时预览的源图长边上限。够屏幕上那块预览区用（约 1000pt 宽），
    /// 又比全分辨率的 4096 便宜一个数量级。
    static let previewSourceMaxPixelSize = 1920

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
        // 刚拖完滑杆、全分辨率的成品还在路上：这时候导会导到上一版。
        guard !isRendering, !isDebouncing else {
            status = "正在出全分辨率的成品，稍等一下再导出。"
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
