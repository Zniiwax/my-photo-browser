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
    /// 成品格式。PNG 无损但大，JPG 有损但小 —— 发社交平台选 JPG，归档选 PNG。
    @Published var exportFormat: ExportFormat = .png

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
    /// 流式导出的进度。非 nil = 正在一边渲染一边写盘。
    @Published private(set) var streamingExportProgress: (done: Int, total: Int)?

    /// 这次是不是"流式导出"：大批量时不在内存里攒成品条，渲染一张写一张。
    ///
    /// 为什么需要它：成品要留在内存里供预览条使用，所以张数被 1.5GB 的预算掐着
    /// （相框这种原图尺寸的成品一张就接近 100MB）。几百张的需求只能靠"不攒"来解决 ——
    /// 代价是批量时没有逐张预览，所以界面上要写明。
    private var streamingExportTarget: (directory: URL, name: String, format: ExportFormat)?
    private var streamingExportWritten: [URL] = []
    private var streamingExportFailed = 0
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
    /// 缓存键必须带上解码尺寸：切 1×→2×、换比例、从别的排版切到相框时，
    /// 同一张照片需要按不同上限重新解码，否则会拿小图去画大画布。
    private static func sourceCacheKey(_ id: String, maxPixelSize: Int) -> String {
        "\(id)@\(maxPixelSize)"
    }
    /// 当前这一轮全分辨率渲染用的解码上限。取色时要按它换算源图坐标。
    private var currentSourceMaxPixelSize: Int = LayoutImageLoader.defaultMaxPixelSize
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

    /// 打开排版面板时主界面选中的文件夹。成品直接写进这里，不另建子文件夹。
    /// nil（还没建工作区）时退回「下载」目录本身。
    private let exportDirectoryOverride: URL?

    init(items: [MediaItem], kind: LayoutKind, exportDirectory: URL? = nil) {
        self.materials = items
        self.kind = kind
        self.exportDirectoryOverride = exportDirectory
        var options = LayoutOptions.defaults(for: kind)
        // 胶片条默认 3 条；照片不够 3 张时按实际张数来 —— 一上来就循环复用看着像出错。
        if kind == .filmstrip { options.frames = min(3, max(1, items.count)) }
        self.options = options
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
        if kind == .filmstrip { self.options.frames = min(3, max(1, materials.count)) }
        if kind.usesSampledColor {
            self.options.fixedColor = carriedColor
            self.options.sampleRegion = carriedRegion
        }
        self.options.sticker = carriedSticker
        // 挪过的位置是按「第几张小图」记的，两种自由摆位的编号含义不同。
        // 离开或切换时清掉，免得散落拼贴的摆位串到横竖混拼上。
        tileOffsets.removeAll()
        tileScales.removeAll()
        tileAnchors.removeAll()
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
        // 换一版 = 整版重摆，之前挪过的位置作废（第 2 张小图已经不是同一张了）。
        tileOffsets.removeAll()
        // 缩放也作废：锚点是相对原来那张小图的，换了摆法就对不上了。
        tileScales.removeAll()
        tileAnchors.removeAll()
        render()
    }

    /// 小图数量：摆法整体变了，挪过的位置同样作废。
    func setTileCount(_ count: Int) {
        let clamped = min(max(1, count), maxTileCount)
        guard options.tiles != clamped else { return }
        options.tiles = clamped
        tileOffsets.removeAll()
        tileScales.removeAll()
        tileAnchors.removeAll()
        render()
    }

    /// 散落拼贴这一版最多能放几张小图：底图之外的照片数（渐变底时是全部照片）。
    /// 一格只放一张，不会再为了填满而循环或截块。
    var maxTileCount: Int {
        guard kind == .scatterCollage else { return 1 }
        let usable = options.background == .photo ? max(1, materials.count - 1) : max(1, materials.count)
        return min(6, usable)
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
        // 胶片条：照片少了，条数跟着收 —— 否则会悄悄变成循环复用。
        if kind == .filmstrip { options.frames = min(options.frames, max(1, materials.count)) }
        if kind == .scatterCollage { options.tiles = min(options.tiles ?? maxTileCount, maxTileCount) }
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
        case .scatterCollage, .filmstrip, .stitch, .frame, .mixedPack: return nil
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

    // MARK: - 拖动照片，调裁切位置

    /// 每张照片自己的裁切位置（键是 `MediaItem.id`），没记录的就是「居中」。
    ///
    /// 按**照片**记而不是按**格子**记：同一张出现在多格里（散落拼贴的复用、胶片条的
    /// 循环、三段式里大图兼小图条）时该一起动 —— 用户拖的是这张照片。
    @Published private(set) var photoFocus: [String: CGPoint] = [:]

    /// 散落拼贴里逐张小图被挪到哪儿了：键是小图下标，值是相对画布的位移（宽高比例）。
    ///
    /// 按**下标**记而不是按照片：摆位属于这一版摆法（同一张复用出现两次时可以分开摆），
    /// 换一版或改张数就作废 —— 那时候「第 2 张小图」已经不是原来那张了。
    @Published private(set) var tileOffsets: [Int: CGPoint] = [:]

    /// 散落拼贴里逐张小图被缩放到多大了：键是小图下标，值是倍率（1 = 原大小）。
    ///
    /// 缩放的是小图本身，所以导出的成品也跟着变。
    @Published private(set) var tileScales: [Int: CGFloat] = [:]

    /// 散落拼贴里逐张小图缩放的锚点：键是小图下标，值是小图内的归一化位置（0–1）。
    ///
    /// 缩放围绕这个点进行 —— 捏哪儿哪儿不动。
    @Published private(set) var tileAnchors: [Int: CGPoint] = [:]

    /// 有没有小图被捏过。界面上据此显示「还原小图」。
    var hasScaledTiles: Bool { !tileScales.isEmpty }

    /// 有没有哪儿被手动挪过（裁切或小图）。界面上据此显示「重置位置」。
    var hasManualFocus: Bool { !photoFocus.isEmpty || !tileOffsets.isEmpty }

    /// 当前这套参数下照片挪不挪得动（图比格子大才有余量）。内缩单图、相框不吃这一套。
    var canMovePhotos: Bool {
        guard let plan = currentPlan else { return false }
        return plan.hasMovablePhoto(sourceSizes: sourceSizes(forPlanAt: previewIndex))
    }

    /// 一次拖动的起点几何。
    ///
    /// 每次移动都基于**起点**算，而不是上一帧：重渲染是异步的，拿还没更新的
    /// 计划当基准，一段拖动会被吃成最后一小步。
    struct PhotoDrag {
        let itemID: String
        let rect: CGRect
        let sourceSize: CGSize
        let startFocus: CGPoint
    }

    /// 这一下按在哪张照片上。落在色块、留白或还没出图时返回 nil。
    func photoDrag(atCanvasPoint point: CGPoint) -> PhotoDrag? {
        guard let plan = currentPlan,
              let hit = plan.photoLayer(atCanvasPoint: point) else { return nil }
        // 1:1 排版每份计划只有一张源图，下标恒为 0。
        let itemIndex = kind.inputRule.perInput ? previewIndex : hit.source.index
        guard renderedMaterials.indices.contains(itemIndex) else { return nil }
        let sizes = sourceSizes(forPlanAt: previewIndex)
        guard sizes.indices.contains(hit.source.index) else { return nil }
        let size = sizes[hit.source.index]
        guard size.width >= 1, size.height >= 1 else { return nil }

        let item = renderedMaterials[itemIndex]
        return PhotoDrag(
            itemID: item.id,
            rect: hit.rect,
            sourceSize: size,
            startFocus: photoFocus[item.id] ?? hit.focus)
    }

    /// 从起点拖了 `delta` 之后这张照片的新位置。拖回正中就当没动过。
    func updatePhotoDrag(_ drag: PhotoDrag, totalCanvasDelta delta: CGSize) {
        let moved = CoverCrop.shiftedFocus(
            from: drag.startFocus,
            byCanvasDelta: delta,
            sourceSize: drag.sourceSize,
            in: drag.rect)
        let stored: CGPoint? = moved == options.focus ? nil : moved
        guard photoFocus[drag.itemID] != stored else { return }
        photoFocus[drag.itemID] = stored
        scheduleRender()
    }

    /// 全部回到居中。
    func resetPhotoFocus() {
        guard hasManualFocus else { return }
        photoFocus.removeAll()
        tileOffsets.removeAll()
        scheduleRender()
    }

    // MARK: - 拖动散落拼贴的小图，摆位置

    /// 一次「挪小图」的起点几何。
    struct TileDrag {
        let index: Int
        let rect: CGRect
        let canvasSize: CGSize
        let startOffset: CGPoint
    }

    /// 这一下按在哪张小图上。散落拼贴和横竖混拼可以挪；其它排版、或按在底图上时返回 nil。
    func tileDrag(atCanvasPoint point: CGPoint) -> TileDrag? {
        guard canMoveTiles,
              let plan = currentPlan else { return nil }
        let canvas = plan.canvasSize
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }
        // 从上往下找（后画的在上层）。矩形按**当前**倍率现算 ——
        // 渲染是异步的，计划里的矩形可能还是缩放前的，拿它判定会点错小图。
        for index in plan.tileBaseRects.indices.reversed() {
            let rect = currentTileRect(index: index, plan: plan)
            guard rect.contains(point) else { continue }
            return TileDrag(
                index: index,
                rect: rect,
                canvasSize: canvas,
                startOffset: effectiveTileOffset(index: index, plan: plan))
        }
        return nil
    }

    /// 从起点拖了 `delta` 之后，这张小图的新位移。挪到画布边就停住。
    func updateTileDrag(_ drag: TileDrag, totalCanvasDelta delta: CGSize) {
        let canvas = drag.canvasSize
        // 夹的是「整块还在画布里」，不是位移本身 —— 每张的余量按它自己的边距算。
        let dx = min(max(delta.width, -drag.rect.minX), canvas.width - drag.rect.maxX)
        let dy = min(max(delta.height, -drag.rect.minY), canvas.height - drag.rect.maxY)
        let moved = CGPoint(
            x: drag.startOffset.x + dx / canvas.width,
            y: drag.startOffset.y + dy / canvas.height)
        let stored: CGPoint? = abs(moved.x) < 0.0005 && abs(moved.y) < 0.0005 ? nil : moved
        guard tileOffsets[drag.index] != stored else { return }
        tileOffsets[drag.index] = stored
        scheduleRender()
    }

    // MARK: - 捏合缩放散落拼贴的小图

    /// 一次捏合的起点状态。
    ///
    /// 捏合开始时的倍率、位移和锚点都记在这儿，之后每一帧都从这份起点算 ——
    /// 渲染是异步的，拿正在更新的计划当基准会把一段捏合吃成最后一小步。
    struct TileScale {
        let index: Int
        /// 小图的原始矩形（未缩放、未加位移）。
        let base: CGRect
        let canvasSize: CGSize
        let startScale: CGFloat
        let startOffset: CGPoint
        /// 捏合中心在小图原始矩形里的归一化位置。
        let anchor: CGPoint
        /// 这次捏合允许的最大倍率（小图不许超过画布本身）。
        let upperScale: CGFloat
    }

    /// 捏合落在哪张小图上。落在底图或空白处返回 nil。
    func beginTileScale(atCanvasPoint point: CGPoint) -> TileScale? {
        guard kind == .scatterCollage,
              let plan = currentPlan else { return nil }
        let canvas = plan.canvasSize
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }
        for index in plan.tileBaseRects.indices.reversed() {
            let rect = currentTileRect(index: index, plan: plan)
            guard rect.contains(point) else { continue }
            let base = plan.tileBaseRects[index]
            let offset = effectiveTileOffset(index: index, plan: plan)
            return TileScale(
                index: index,
                base: base,
                canvasSize: canvas,
                startScale: tileScales[index] ?? 1,
                startOffset: offset,
                anchor: ScatterTile.anchor(
                    atCanvasPoint: point, base: base, offset: offset, canvas: canvas),
                upperScale: ScatterTile.upperScale(base: base, canvas: canvas))
        }
        return nil
    }

    /// 捏合过程中更新这张小图的大小。
    ///
    /// 缩放围绕锚点进行 —— 捏住的那个点在画面上不动。
    /// 位移跟着一起重算：小图变大后可能顶出画布，要钉回边上。
    func updateTileScale(_ scale: TileScale, magnification: CGFloat) {
        let next = ScatterTile.clampedScale(
            scale.startScale * magnification, upper: scale.upperScale)
        let currentScale = tileScales[scale.index] ?? 1
        let currentAnchor = tileAnchors[scale.index] ?? CGPoint(x: 0.5, y: 0.5)
        // 锚点变了也得写回去 —— 否则下一次捏合会用旧锚点，小图会「跳」一下。
        let anchorMoved = abs(currentAnchor.x - scale.anchor.x) > 0.0005
            || abs(currentAnchor.y - scale.anchor.y) > 0.0005
        guard abs(currentScale - next) > 0.0005 || anchorMoved else { return }
        tileScales[scale.index] = next
        tileAnchors[scale.index] = scale.anchor
        let raw = ScatterTile.scaled(
            base: scale.base, scale: next, anchor: scale.anchor,
            offset: scale.startOffset, canvas: scale.canvasSize)
        let clamped = ScatterTile.clamped(raw, canvas: scale.canvasSize)
        let moved = ScatterTile.offset(
            forClamped: clamped, base: scale.base, scale: next,
            anchor: scale.anchor, canvas: scale.canvasSize)
        tileOffsets[scale.index] = (abs(moved.x) < 0.0005 && abs(moved.y) < 0.0005) ? nil : moved
        scheduleRender()
    }

    /// 还原小图：清掉所有缩放。
    func resetTileScales() {
        guard hasScaledTiles else { return }
        tileScales.removeAll()
        tileAnchors.removeAll()
        scheduleRender()
    }

    /// 小图当前该在哪儿：按现在的倍率、锚点和位移算，并钳制在画布内。
    private func currentTileRect(index: Int, plan: LayoutPlan) -> CGRect {
        guard plan.tileBaseRects.indices.contains(index) else { return .zero }
        let raw = ScatterTile.scaled(
            base: plan.tileBaseRects[index],
            scale: tileScales[index] ?? 1,
            anchor: tileAnchors[index] ?? CGPoint(x: 0.5, y: 0.5),
            offset: tileOffsets[index] ?? .zero,
            canvas: plan.canvasSize)
        return ScatterTile.clamped(raw, canvas: plan.canvasSize)
    }

    /// 小图当前真正的位移。
    ///
    /// 缩放可能把小图顶出画布，规划层会把它钉在边上 —— 这时存的位移和画面对不上。
    /// 这里按「钳制后的矩形」反解一次，状态和画面就对齐了，
    /// 不会出现「捏一下小图就跳位」。
    private func effectiveTileOffset(index: Int, plan: LayoutPlan) -> CGPoint {
        guard plan.tileBaseRects.indices.contains(index) else { return tileOffsets[index] ?? .zero }
        let base = plan.tileBaseRects[index]
        let scale = tileScales[index] ?? 1
        let anchor = tileAnchors[index] ?? CGPoint(x: 0.5, y: 0.5)
        let raw = ScatterTile.scaled(
            base: base, scale: scale, anchor: anchor,
            offset: tileOffsets[index] ?? .zero, canvas: plan.canvasSize)
        let clamped = ScatterTile.clamped(raw, canvas: plan.canvasSize)
        return ScatterTile.offset(
            forClamped: clamped, base: base, scale: scale, anchor: anchor, canvas: plan.canvasSize)
    }

    /// 能不能挪照片：散落拼贴和横竖混拼有自由摆位，别的排版格子是定死的。
    var canMoveTiles: Bool { kind == .scatterCollage || kind == .mixedPack }

    /// 当前这一份成品的源图尺寸，顺序与 plan 里的 `source.index` 对齐。
    private func sourceSizes(forPlanAt index: Int) -> [CGSize] {
        let items = kind.inputRule.perInput
            ? (renderedMaterials.indices.contains(index) ? [renderedMaterials[index]] : [])
            : renderedMaterials
        let key = { Self.sourceCacheKey($0, maxPixelSize: self.currentSourceMaxPixelSize) }
        return items.map { item in
            if let size = sourceSizeCache[key(item.id)] { return size }
            guard let image = sourceCache[key(item.id)] else { return .zero }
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
            let itemIDs = loaded.map(\.item.id)
            let photoFocus = self.photoFocus
            let tileOffsets = self.tileOffsets
            let tileScales = self.tileScales
            let tileAnchors = self.tileAnchors
            let started = Date()
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let plans = Self.makePlans(
                    kind: kind, options: options,
                    itemIDs: itemIDs, sources: images,
                    frameInfos: infos, photoFocus: photoFocus,
                    tileOffsets: tileOffsets,
                    tileScales: tileScales, tileAnchors: tileAnchors,
                    preview: true)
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
                if self.streamingExportTarget != nil {
                    // 流式导出：成品不留在内存里，所以不受预算限制，整批都出。
                    self.batchLimitNotice = nil
                } else {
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
                }
            } else if let limit = kind.inputRule.maximum {
                needed = Array(items.prefix(limit))
            } else {
                needed = items
            }

            let wantsColor = kind.usesSampledColor
            let maxPixelSize = Self.sourceMaxPixelSize(kind: kind, options: options)
            // 记下这一轮用的解码上限，取色换算和源图缓存键都跟着它走。
            self.currentSourceMaxPixelSize = maxPixelSize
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
            var unreadableItems: [MediaItem] = []

            for start in stride(from: 0, to: needed.count, by: max(1, chunkSize)) {
                let chunk = Array(needed[start..<min(start + max(1, chunkSize), needed.count)])
                let loaded = await self.loadSources(
                    for: chunk,
                    maxPixelSize: maxPixelSize,
                    cache: !kind.inputRule.perInput)
                guard !Task.isCancelled else { return }
                unreadable += chunk.count - loaded.count
                // 记下读不出来的那些：HEIC 读不出来要单独说一声（原因不一样）。
                if loaded.count < chunk.count {
                    let loadedIDs = Set(loaded.map(\.item.id))
                    unreadableItems.append(contentsOf: chunk.filter { !loadedIDs.contains($0.id) })
                }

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
                let itemIDs = loaded.map(\.item.id)
                let photoFocus = self.photoFocus
                let tileOffsets = self.tileOffsets
                let tileScales = self.tileScales
                let tileAnchors = self.tileAnchors
                let result = await Task.detached(priority: .userInitiated) {
                    () -> ([CGImage], [LayoutPlan], LayoutColor?) in
                    let chunkPlans = Self.makePlans(
                        kind: kind, options: options,
                        itemIDs: itemIDs, sources: batch.images,
                        frameInfos: frameInfos, photoFocus: photoFocus,
                        tileOffsets: tileOffsets,
                        tileScales: tileScales, tileAnchors: tileAnchors)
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

                if let target = self.streamingExportTarget {
                    // 流式：写完就放掉，不进 outputs —— 这就是"不攒成品条"。
                    for (index, image) in result.0.enumerated() {
                        let source = loaded.indices.contains(index) ? loaded[index].item.fileName : nil
                        if let url = try? LayoutExporter.write(
                            image, into: target.directory, name: target.name,
                            sourceName: source, format: target.format) {
                            self.streamingExportWritten.append(url)
                        } else {
                            self.streamingExportFailed += 1
                        }
                    }
                    self.streamingExportProgress = (
                        min(start + chunk.count, needed.count), needed.count)
                } else {
                    outputs.append(contentsOf: result.0)
                    plans.append(contentsOf: Array(result.1.prefix(result.0.count)))
                }
                // 素材清单两种模式都要记：下面那个「至少读出来几张」的判断要靠它。
                // 它只是 MediaItem（小结构体），不是像素，几百条也无所谓。
                renderedItems.append(contentsOf: loaded.map(\.item))
                if autoColor == nil { autoColor = result.2 }
            }

            guard !Task.isCancelled, self.generation == current else { return }

            guard renderedItems.count >= kind.inputRule.minimum else {
                if let target = self.streamingExportTarget {
                    // 流式导出中途失败：把已经写出去的数量如实说清楚，别让人以为全成了。
                    self.finishStreamingExport(
                        directory: target.directory,
                        failure: "这些照片都读不出来。")
                    return
                }
                self.isRendering = false
                self.isPreparing = false
                self.outputs = []
                self.plans = []
                self.status = renderedItems.isEmpty
                    ? "这些照片都读不出来。" + (Self.unreadableHint(for: unreadableItems) ?? "")
                    : "有 \(unreadable) 张读不出来，剩下的不够「\(kind.title)」用。"
                    + (Self.unreadableHint(for: unreadableItems) ?? "")
                return
            }

            self.isRendering = false
            self.isPreparing = false
            if let target = self.streamingExportTarget {
                // 流式导出：成品已经在磁盘上了，内存里不留 —— 也不动中间的预览条，
                // 免得导出期间画面突然空掉。
                self.renderedMaterials = renderedItems
                self.finishStreamingExport(directory: target.directory, failure: nil)
                return
            }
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
                    + (Self.unreadableHint(for: unreadableItems) ?? "")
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
        itemIDs: [String],
        sources: [CGImage],
        frameInfos: [FrameInfo?],
        photoFocus: [String: CGPoint],
        tileOffsets: [Int: CGPoint],
        tileScales: [Int: CGFloat],
        tileAnchors: [Int: CGPoint],
        preview: Bool = false
    ) -> [LayoutPlan] {
        var base = options
        // 底图 / 小图 / 条的位置微调由模型保管，规划前再填进去（只散落拼贴读它）。
        base.tileOffsets = tileOffsets
        base.tileScales = tileScales
        base.tileAnchors = tileAnchors
        if kind.inputRule.perInput {
            return sources.enumerated().compactMap { index, image in
                var perSource = base
                perSource.frameInfo = frameInfos.indices.contains(index) ? frameInfos[index] : nil
                // 1:1 排版每份计划只喂一张源图，`source.index` 恒为 0 ——
                // 把这一张调过的位置填到 0 上，不然「逐张微调」在这类排版里会失灵。
                perSource.focusOverrides = [:]
                if itemIDs.indices.contains(index), let focus = photoFocus[itemIDs[index]] {
                    perSource.focusOverrides = [0: focus]
                }
                return LayoutPlanner.plan(
                    kind: kind, options: perSource, sources: [image], preview: preview)
            }
        }
        // N:1：源图下标就是 `sources` 的下标，逐张把调过的位置填进去。
        base.focusOverrides = [:]
        for (index, id) in itemIDs.enumerated() {
            if let focus = photoFocus[id] { base.focusOverrides[index] = focus }
        }
        return LayoutPlanner.plan(
            kind: kind, options: base, sources: sources, preview: preview).map { [$0] } ?? []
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
    /// 相框和「原图尺寸」混拼要按原分辨率解；别的排版按成品画布长边 ×1.15 解，
    /// 再高就是浪费。上限 6144，和查看器一致。
    static func sourceMaxPixelSize(kind: LayoutKind, options: LayoutOptions) -> Int {
        if kind == .frame { return LayoutImageLoader.defaultMaxPixelSize }
        if kind == .mixedPack && options.packNativeSize {
            // 原图尺寸拼图：源图就是成品的像素来源，必须按原分辨率解。
            return LayoutImageLoader.defaultMaxPixelSize
        }
        if kind == .stitch {
            // 长图每段的宽度就是照片要铺到的宽度（1080 × 档位），
            // 源图得比它宽才不糊 —— 竖图的长边比宽度大得多，所以按 2 倍留。
            let width = StitchLayout.canvasWidth * options.canvasScale.multiplier
            let needed = Int((width * 2 * 1.15).rounded())
            return min(LayoutImageLoader.defaultMaxPixelSize, max(1656, needed))
        }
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
                let key = Self.sourceCacheKey(item.id, maxPixelSize: maxPixelSize)
                if let cached = sourceCache[key] {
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
                let key = Self.sourceCacheKey(items[index].id, maxPixelSize: maxPixelSize)
                sourceSizeCache[key] = CGSize(width: image.width, height: image.height)
                if cache {
                    sourceCache[key] = image
                    // 1× / 2× / 4× / 相框各存一份，键里带尺寸后要给它一个上限。
                    if sourceCache.count > 24 {
                        sourceCache.removeValue(forKey: sourceCache.keys.first!)
                    }
                }
            }
        }
        return zip(items, loaded).compactMap { item, image in
            guard let image else { return nil }
            return (item, image)
        }
    }

    /// 读不出来的素材里要是混着 HEIC，就单独说一句。
    ///
    /// macOS 自带的 ImageIO 能解 HEIC（HEIC 的 EXIF 也读得到），
    /// 所以这里读不出来多半是文件本身有问题 —— 损坏，或者 10bit HDR 之类
    /// ImageIO 解不了的 HEIC。说清楚「换个格式」比只说「读不出来」有用。
    static func unreadableHint(for items: [MediaItem]) -> String? {
        let heic = items.filter { ["heic", "heif"].contains($0.url.pathExtension.lowercased()) }
        guard !heic.isEmpty else { return nil }
        return "其中 \(heic.count) 张是 HEIC：先用「预览」打开另存为 JPG，再选进来。"
    }

    // MARK: - 导出

    /// 导出到哪里：打开面板时主界面选中的那个文件夹，**直接写进去，不新建子文件夹**。
    ///
    /// 没有工作区（没选中任何文件夹）时退回「下载」目录本身 —— 同样不新建子文件夹。
    var exportDirectory: URL {
        if let exportDirectoryOverride { return exportDirectoryOverride }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// 这次要不要走流式：1:1 排版、而且张数超过内存预算的上限。
    var shouldStreamExport: Bool {
        kind.inputRule.perInput
            && materials.count > Self.perInputBatchLimit(kind: kind, options: options)
    }

    /// 大批量导出：不出成品条，渲染一张写一张。
    ///
    /// 和普通导出的区别只有一处 —— **不把成品留在内存里**，所以不受 1.5GB 预算的限制。
    /// 代价是这批没有逐张预览（本来就是超过上限的那一批，预览条里只有前几张）。
    func exportStreaming() {
        guard streamingExportTarget == nil else { return }
        guard !isRendering, !isDebouncing else {
            status = "正在出全分辨率的成品，稍等一下再导出。"
            return
        }
        streamingExportTarget = (exportDirectory, kind.title, exportFormat)
        streamingExportWritten = []
        streamingExportFailed = 0
        streamingExportProgress = (0, materials.count)
        status = "正在流式导出 \(materials.count) 张（不逐张预览）…"
        render()
    }

    /// 收尾：报数、把结果记到 `lastExportURLs`（供「在访达中显示」用）。
    private func finishStreamingExport(directory: URL, failure: String?) {
        let written = streamingExportWritten
        let failed = streamingExportFailed
        streamingExportTarget = nil
        streamingExportProgress = nil
        lastExportURLs = written
        if let failure {
            status = failure
        } else if written.isEmpty {
            status = "没能写出任何成品。"
        } else {
            status = failed > 0
                ? "流式导出 \(written.count) 张（有 \(failed) 张写失败）到「\(directory.lastPathComponent)」"
                : "流式导出 \(written.count) 张到「\(directory.lastPathComponent)」（没逐张预览）"
        }
    }

    func export() {
        if shouldStreamExport {
            exportStreaming()
            return
        }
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
                // 1:1 排版（一张进一张出）：文件名带上源图名，比「-3」有用得多。
                // 多图合一的排版没有"唯一的源图"，仍然用序号。
                let source = kind.inputRule.perInput && renderedMaterials.indices.contains(index)
                    ? renderedMaterials[index].fileName
                    : nil
                let number = (source == nil && outputs.count > 1) ? index + 1 : nil
                written.append(try LayoutExporter.write(
                    image,
                    into: exportDirectory,
                    name: kind.title,
                    sourceName: source,
                    index: number,
                    format: exportFormat))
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
