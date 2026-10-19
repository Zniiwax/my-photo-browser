import Foundation
import CoreGraphics

/// 把「排版 + 参数 + 输入照片」算成一份纯几何的绘制计划。
///
/// 整个过程不画任何像素，取色除外 —— 所以每个数字都可以直接和 skill 版的
/// `compose.py` 打印的 JSON 对齐，单测能验到像素级以外的所有东西。
public enum LayoutPlanner {

    public static func plan(
        kind: LayoutKind,
        options: LayoutOptions,
        sources: [CGImage]
    ) -> LayoutPlan? {
        let rule = kind.inputRule
        // 用引擎的底线，不是界面的下限 —— 单张也允许出图（走兜底方案）。
        guard sources.count >= LayoutKind.engineMinimumSources else { return nil }

        var notes: [LayoutNoteKind] = []
        if sources.count < rule.recommended {
            notes.append(.belowRecommended(selected: sources.count, recommended: rule.recommended))
        }

        // 超出上限的输入忽略；1:1 排版没有上限（每张各出一张）。
        let limit = rule.maximum ?? sources.count
        let used = Array(sources.prefix(limit))
        if sources.count > limit {
            notes.append(.truncated(used: used.count, ignored: sources.count - limit))
        }

        switch kind {
        case .colorBlockSingle:
            return colorBlockSingle(options: options, sources: used, notes: notes)
        case .insetPhoto:
            return insetPhoto(options: options, sources: used, notes: notes)
        case .scatterCollage:
            return scatterCollage(options: options, sources: used, notes: notes)
        case .threeBand:
            return threeBand(options: options, sources: used, notes: notes)
        case .filmstrip:
            return filmstrip(options: options, sources: used, notes: notes)
        case .frame:
            return frame(options: options, sources: used, notes: notes)
        }
    }

    // MARK: - 01 色块 + 单图

    static func colorBlockSingle(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let photo = sources[0]
        let size = canvasSize(options: options, photo: photo)
        let width = pyRound(size.width)
        let height = pyRound(size.height)
        let blockHeight = pyRound(CGFloat(height) * options.split)
        let (color, sampled) = resolveColor(options: options, photo: photo)

        let layers: [LayoutLayer] = [
            .solid(
                rect: CGRect(x: 0, y: 0, width: width, height: height),
                color: color),
            .photo(
                source: PhotoSource(index: 0),
                rect: CGRect(x: 0, y: blockHeight, width: width, height: max(0, height - blockHeight)),
                focus: options.focus(forSource: 0))
        ]

        return LayoutPlan(
            kind: .colorBlockSingle,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            colors: ["block_color": color],
            sampledColors: sampled ? ["block_color"] : [],
            geometry: ["split": Double(options.split), "block_h": Double(blockHeight)],
            sourceIndices: [0],
            // 第 2 层就是照片（第 1 层是色块）。
            colorSourceLayerIndex: 1,
            notes: notes)
    }

    // MARK: - 02 内缩单图

    static func insetPhoto(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let photo = sources[0]
        let size = canvasSize(options: options, photo: photo)
        let width = pyRound(size.width)
        let height = pyRound(size.height)

        var margin = pyRound(CGFloat(width) * options.inset)
        // Python 版在留白把照片挤到 100px 以下时直接报错。
        // 界面里不该因为一个滑块就失败，所以这里改成把留白收回来，并记一条提示。
        var noteKinds = notes
        let maxMargin = max(0, min(CGFloat(width), CGFloat(height)) - 100) / 2
        if CGFloat(margin) > maxMargin {
            margin = Int(maxMargin.rounded(.toNearestOrEven))
            noteKinds.append(.clampedGeometry)
        }

        let boxWidth = max(1, width - 2 * margin)
        let boxHeight = max(1, height - 2 * margin)
        let (color, sampled) = resolveColor(options: options, photo: photo)

        let layers: [LayoutLayer] = [
            .solid(
                rect: CGRect(x: 0, y: 0, width: width, height: height),
                color: color),
            .photo(
                source: PhotoSource(index: 0),
                rect: CGRect(x: margin, y: margin, width: boxWidth, height: boxHeight),
                focus: options.focus(forSource: 0))
        ]

        return LayoutPlan(
            kind: .insetPhoto,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            colors: ["bg_color": color],
            sampledColors: sampled ? ["bg_color"] : [],
            geometry: [
                "inset_px": Double(margin),
                "inset_ratio": Double(options.inset),
                "box_w": Double(boxWidth),
                "box_h": Double(boxHeight)
            ],
            sourceIndices: [0],
            // 第 2 层是内缩的照片（第 1 层是底色）。
            colorSourceLayerIndex: 1,
            notes: noteKinds)
    }

    // MARK: - 03 散落拼贴

    static func scatterCollage(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let size = canvasSize(options: options, photo: sources[0])
        let width = pyRound(size.width)
        let height = pyRound(size.height)
        var layers: [LayoutLayer] = []
        var noteKinds = notes
        var tiles: [PhotoSource] = []

        switch options.background {
        case .photo:
            layers.append(.dimmedPhoto(
                source: PhotoSource(index: 0),
                rect: CGRect(x: 0, y: 0, width: width, height: height),
                focus: options.focus(forSource: 0),
                amount: min(0.85, options.dim)))
            if sources.count > 1 {
                tiles = (1..<sources.count).map { PhotoSource(index: $0) }
            } else {
                // 只有一张时，从这张里截六块当小图 —— 这是规格里的兜底方案。
                tiles = derivedTiles(image: sources[0])
                noteKinds.append(.tilesDerivedFromSinglePhoto)
            }
        case .gradient:
            layers.append(.gradient(
                rect: CGRect(x: 0, y: 0, width: width, height: height),
                top: options.gradientTop,
                bottom: options.gradientBottom))
            tiles = (0..<sources.count).map { PhotoSource(index: $0) }
        }

        guard !tiles.isEmpty else {
            return LayoutPlan(
                kind: .scatterCollage,
                canvasSize: CGSize(width: width, height: height),
                layers: layers,
                geometry: ["tiles": 0, "seed": Double(options.seed)],
                notes: noteKinds)
        }

        // 一格一张照片：不循环复用、也不从同一张里截块凑数。
        //
        // 以前为了把格子填满，会把源图截一小块再铺进去 —— 等于把照片放大两三倍，
        // 糊得没法看（只有 2 张素材时最明显）。现在能放几张就摆几张：
        // 2 张 = 压暗的底图 + 一张偏大的小图。
        let available = min(6, tiles.count)
        let count = max(1, min(available, options.tiles ?? available))
        let pool = Array(tiles.prefix(count))
        let boxes = planTiles(
            count: count,
            seed: options.seed,
            gap: Double(options.tileGap),
            margin: Double(options.margin))

        var placed: [CGRect] = []
        for (index, box) in boxes.enumerated() {
            var rect = CGRect(
                x: pyRound(box.minX * CGFloat(width)),
                y: pyRound(box.minY * CGFloat(height)),
                width: pyRound(box.width * CGFloat(width)),
                height: pyRound(box.height * CGFloat(height)))
            // 手动拖过的小图：位移按画布比例存，挪完不许整块跑出画布。
            if let offset = options.tileOffsets[index] {
                rect.origin.x = clampOrigin(
                    rect.origin.x + CGFloat(pyRound(offset.x * CGFloat(width))),
                    extent: rect.width, limit: CGFloat(width))
                rect.origin.y = clampOrigin(
                    rect.origin.y + CGFloat(pyRound(offset.y * CGFloat(height))),
                    extent: rect.height, limit: CGFloat(height))
            }
            layers.append(.photo(
                source: pool[index],
                rect: rect,
                focus: options.focus(forSource: pool[index].index)))
            placed.append(rect)
        }

        return LayoutPlan(
            kind: .scatterCollage,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            geometry: [
                "tiles": Double(count),
                "seed": Double(options.seed),
                "gap": Double(options.tileGap),
                "margin": Double(options.margin),
                "dim": options.background == .photo ? Double(options.dim) : 0
            ],
            tileRects: placed,
            sourceIndices: pool.map(\.index),
            notes: noteKinds)
    }

    // MARK: - 04 三段式

    static func threeBand(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let size = canvasSize(options: options, photo: sources[0])
        let width = pyRound(size.width)
        let height = pyRound(size.height)

        var topHeight = pyRound(CGFloat(height) * options.topRatio)
        var midHeight = pyRound(CGFloat(height) * options.midRatio)
        var bottomHeight = height - topHeight - midHeight
        var noteKinds = notes

        // Python 版在这里直接报错；界面里改成压回可用的高度。
        if bottomHeight < 100 {
            noteKinds.append(.clampedGeometry)
            var overflow = 100 - bottomHeight
            let midCut = min(midHeight, overflow)
            midHeight -= midCut
            overflow -= midCut
            if overflow > 0 { topHeight = max(0, topHeight - overflow) }
            bottomHeight = height - topHeight - midHeight
        }

        let big = sources[0]
        var strip: [PhotoSource]
        if sources.count >= 4 {
            strip = (1..<4).map { PhotoSource(index: $0) }
        } else if sources.count > 1 {
            // 小图条不够 3 张：按 Python 的做法退回「把大图横切三段」，
            // 但先把已经给了的照片用上，多余的槽位再由大图补。
            strip = (1..<sources.count).map { PhotoSource(index: $0) }
            strip.append(contentsOf: splitThirds(image: big).prefix(3 - strip.count))
            noteKinds.append(.stripSplitFromSinglePhoto)
        } else {
            strip = splitThirds(image: big)
            noteKinds.append(.stripSplitFromSinglePhoto)
        }

        var layers: [LayoutLayer] = []
        let cellWidth = width / 3
        for (index, source) in strip.prefix(3).enumerated() {
            let x = index * cellWidth
            let w = index < 2 ? cellWidth : width - x
            layers.append(.photo(
                source: source,
                rect: CGRect(x: x, y: 0, width: max(0, w), height: topHeight),
                focus: options.focus(forSource: source.index)))
        }

        let (color, sampled) = resolveColor(options: options, photo: big)
        layers.append(.solid(
            rect: CGRect(x: 0, y: topHeight, width: width, height: midHeight),
            color: color))
        layers.append(.photo(
            source: PhotoSource(index: 0),
            rect: CGRect(x: 0, y: topHeight + midHeight, width: width, height: max(0, bottomHeight)),
            focus: options.focus(forSource: 0)))

        return LayoutPlan(
            kind: .threeBand,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            colors: ["band_color": color],
            sampledColors: sampled ? ["band_color"] : [],
            geometry: [
                "top_h": Double(topHeight),
                "mid_h": Double(midHeight),
                "bottom_h": Double(bottomHeight),
                "cell_w": Double(cellWidth)
            ],
            sourceIndices: [0] + strip.prefix(3).map(\.index),
            // 取色用的是下面那张大图，也就是最后一层。
            colorSourceLayerIndex: layers.count - 1,
            notes: noteKinds)
    }

    // MARK: - 06 相框

    /// 相框：照片按原尺寸放中间，四边加留白，留白里排机型和曝光参数。
    ///
    /// 和别的排版不同，相框的画布是**照片 + 留白**，所以成品是全分辨率的
    /// （不会被压到 1080 宽）—— 这正是相框该有的样子。
    static func frame(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let photo = sources[0]
        let template = options.frameTemplateID
            .flatMap { FrameTemplate.template(id: $0) } ?? FrameTemplate.builtIn[0]
        let composition = FrameComposer.compose(
            template: template,
            info: options.frameInfo ?? FrameInfo(),
            photoWidth: photo.width,
            photoHeight: photo.height,
            marginScale: options.frameMarginScale,
            sticker: options.sticker)

        let layers: [LayoutLayer] = [
            .solid(
                rect: CGRect(origin: .zero, size: composition.canvasSize),
                color: composition.background),
            .photo(
                source: PhotoSource(index: 0),
                rect: composition.photoRect,
                focus: options.focus(forSource: 0))
        ]

        return LayoutPlan(
            kind: .frame,
            canvasSize: composition.canvasSize,
            layers: layers,
            colors: ["bg_color": composition.background],
            geometry: [
                "pad_left": Double(composition.photoRect.minX),
                "pad_top": Double(composition.photoRect.minY),
                "pad_bottom": Double(composition.canvasSize.height - composition.photoRect.maxY),
                "lines": Double(composition.lineCount)
            ],
            sourceIndices: [0],
            frameTexts: composition.texts,
            frameLogos: composition.logos,
            frameStickers: composition.stickers,
            frameScrim: composition.scrim,
            notes: notes)
    }

    // MARK: - 05 胶片条

    static func filmstrip(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind]
    ) -> LayoutPlan {
        let size = canvasSize(options: options, photo: sources[0])
        let width = pyRound(size.width)
        let height = pyRound(size.height)
        let frames = max(1, options.frames)

        var gap = pyRound(CGFloat(height) * options.seamRatio)
        var frameHeight = (height - (frames - 1) * gap) / frames
        var noteKinds = notes

        // Python 版在单张放不下时直接报错；这里把条缝收窄到能放下。
        if frameHeight < 50 {
            noteKinds.append(.clampedGeometry)
            gap = frames > 1 ? max(0, (height - frames * 50) / (frames - 1)) : 0
            frameHeight = (height - (frames - 1) * gap) / frames
        }

        let reused = sources.count < frames
        if reused { noteKinds.append(.framesReused) }
        // 照片不够条数时循环复用，对应 Python 的 images * (frames // len + 1)。
        let pool = (0..<frames).map { $0 % sources.count }

        var layers: [LayoutLayer] = [
            .solid(rect: CGRect(x: 0, y: 0, width: width, height: height), color: options.seamColor)
        ]
        for index in 0..<frames {
            layers.append(.photo(
                source: PhotoSource(index: pool[index]),
                rect: CGRect(
                    x: 0,
                    y: index * (frameHeight + gap),
                    width: width,
                    height: max(0, frameHeight)),
                focus: options.focus(forSource: pool[index])))
        }

        return LayoutPlan(
            kind: .filmstrip,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            colors: ["bg_color": options.seamColor],
            geometry: [
                "frames": Double(frames),
                "frame_h": Double(frameHeight),
                "frame_ratio": frameHeight > 0 ? Double(width) / Double(frameHeight) : 0,
                "gap_px": Double(gap)
            ],
            sourceIndices: (0..<frames).map { $0 % sources.count },
            notes: noteKinds)
    }

    // MARK: - 公共

    /// Python 的 `int(round(x))` 用的是银行家舍入，跟着它走才能和 skill 版对齐。
    static func pyRound(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 0 }
        return Int(value.rounded(.toNearestOrEven))
    }

    /// 把一个原点夹进「整块还在画布里」的范围。
    static func clampOrigin(_ value: CGFloat, extent: CGFloat, limit: CGFloat) -> CGFloat {
        min(max(value, 0), max(0, limit - extent))
    }

    /// 画布尺寸。`auto` 只在内缩单图里是默认值，但它对任何排版都安全可用。
    static func canvasSize(options: LayoutOptions, photo: CGImage) -> CGSize {
        let base = baseCanvasSize(options: options, photo: photo)
        let multiplier = options.canvasScale.multiplier
        guard multiplier != 1 else { return base }
        return CGSize(
            width: max(1, (base.width * multiplier).rounded(.toNearestOrEven)),
            height: max(1, (base.height * multiplier).rounded(.toNearestOrEven)))
    }

    static func baseCanvasSize(options: LayoutOptions, photo: CGImage) -> CGSize {
        if let canvas = options.canvas, canvas.width >= 1, canvas.height >= 1 {
            return canvas
        }
        if let preset = options.ratio.pixelSize { return preset }

        let longEdge = layoutAutoCanvasLongEdge
        let width = CGFloat(photo.width)
        let height = CGFloat(photo.height)
        guard width >= 1, height >= 1 else { return CGSize(width: longEdge, height: longEdge) }
        if width >= height {
            return CGSize(
                width: longEdge,
                height: max(1, (longEdge * height / width).rounded(.toNearestOrEven)))
        }
        return CGSize(
            width: max(1, (longEdge * width / height).rounded(.toNearestOrEven)),
            height: longEdge)
    }

    /// 用户指定了颜色就用指定的，否则自动取色。
    static func resolveColor(options: LayoutOptions, photo: CGImage) -> (LayoutColor, Bool) {
        if let fixed = options.fixedColor { return (fixed, false) }
        return (
            BlockColorSampler.sample(
                photo,
                region: options.sampleRegion,
                saturate: options.saturate,
                valueScale: options.valueScale),
            true)
    }

    /// 只有一张照片时，从这张里截六块当小图（对应 Python 的 `derived_tiles`）。
    ///
    /// `index` 是这张照片在计划里的源图下标 —— 照片不够分、需要从某一张里再截几块时，
    /// 截出来的块也得指向同一下标，不能一律写 0。
    static func derivedTiles(image: CGImage, index: Int = 0) -> [PhotoSource] {
        let boxes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (0.04, 0.06, 0.52, 0.44),
            (0.50, 0.10, 0.46, 0.40),
            (0.18, 0.52, 0.56, 0.42),
            (0.56, 0.46, 0.40, 0.46),
            (0.04, 0.42, 0.42, 0.42),
            (0.30, 0.24, 0.44, 0.36)
        ]
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        return boxes.map { x, y, boxWidth, boxHeight in
            // Python 这里用 int() 截断，不是四舍五入。
            let rect = CGRect(
                x: (x * width).rounded(.towardZero),
                y: (y * height).rounded(.towardZero),
                width: ((x + boxWidth) * width).rounded(.towardZero) - (x * width).rounded(.towardZero),
                height: ((y + boxHeight) * height).rounded(.towardZero) - (y * height).rounded(.towardZero))
            return PhotoSource(index: index, crop: rect)
        }
    }

    /// 把一张照片横切三段（对应 Python 的 `split_thirds`）。
    ///
    /// 注意 Python 用的是整除 `photo.width // 3`，余数那几列会被丢掉 —— 这里保持一致。
    static func splitThirds(image: CGImage) -> [PhotoSource] {
        let width = image.width / 3
        let height = image.height
        guard width > 0 else { return [] }
        return (0..<3).map { index in
            PhotoSource(
                index: 0,
                crop: CGRect(x: index * width, y: 0, width: width, height: height))
        }
    }

    // MARK: - 散落拼贴的摆放

    /// 左右两栏交错 + （3 张以上时）底部一张通栏，整体铺满画布。
    /// 返回相对坐标（0–1），和 Python 版 `plan_tiles` 结构一致。
    static func planTiles(count: Int, seed: Int, gap: Double, margin: Double) -> [CGRect] {
        var random = SeededRandom(seed: seed)
        let available = 1 - 2 * margin

        // 只有一张小图：不硬拆成两栏 —— 一张偏大的、随机偏一侧的图更像拼贴，
        // 也不会把照片压进又细又长的框里。
        if count <= 1 {
            let width = available * random.uniform(0.60, 0.70)
            let height = available * random.uniform(0.50, 0.60)
            return [CGRect(
                x: margin + (available - width) * random.uniform(0.12, 0.88),
                y: margin + (available - height) * random.uniform(0.12, 0.88),
                width: width,
                height: height)]
        }

        let columnGap = available * random.uniform(0.045, 0.075)
        let leftWidth = available * random.uniform(0.50, 0.58)
        let rightWidth = available - leftWidth - columnGap

        let spanning = count >= 3 ? 1 : 0
        let body = count - spanning
        let leftCount = (body + 1) / 2
        let rightCount = body - leftCount

        let spanHeight = spanning == 1 ? available * random.uniform(0.26, 0.33) : 0
        let bodyHeight = available - spanHeight - (spanning == 1 ? gap : 0)

        var columns: [[CGRect]] = []
        let columnSpecs: [(CGFloat, Double, Int)] = [
            (margin, leftWidth, leftCount),
            (margin + leftWidth + columnGap, rightWidth, rightCount)
        ]
        for (x, columnWidth, n) in columnSpecs {
            var tiles: [CGRect] = []
            if n > 0 {
                let usable = bodyHeight - Double(n - 1) * gap
                var weights = (0..<n).map { _ in random.uniform(0.85, 1.15) }
                // 每栏第一张最大。
                weights[0] = weights.max() ?? 1
                let total = weights.reduce(0, +)
                var y = margin
                for weight in weights {
                    let height = usable * weight / total
                    tiles.append(CGRect(x: x, y: y, width: columnWidth, height: height))
                    y += height + gap
                }
            }
            columns.append(tiles)
        }

        // 左右交错，读图顺序更自然。
        var boxes: [CGRect] = []
        let depth = max(columns[0].count, columns[1].count)
        for index in 0..<depth {
            for column in columns where index < column.count {
                boxes.append(column[index])
            }
        }

        if spanning == 1 {
            let width = available * random.uniform(0.44, 0.58)
            let jittered = (1 - width) / 2 + random.uniform(-0.05, 0.05)
            let x = max(margin, min(1 - margin - width, jittered))
            boxes.append(CGRect(
                x: x,
                y: margin + bodyHeight + gap,
                width: width,
                height: spanHeight))
        }
        return boxes
    }
}

/// 可复现的伪随机数发生器（SplitMix64）。
///
/// **和 Python 版不是同一个随机源**：同一个 seed 不会摆出和 `compose.py` 完全一样的
/// 构图，但「同一个 seed + 同一组照片 = 同一个结果」这条性质是一致的，
/// 所以「换一版」的行为对得上。
struct SeededRandom {
    private var state: UInt64

    init(seed: Int) {
        state = UInt64(truncatingIfNeeded: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15
            &+ 0x2545_F491_4F6C_DD1D
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// [0, 1) 均匀分布。
    mutating func unit() -> Double {
        Double(next() >> 11) * 0x1.0p-53
    }

    mutating func uniform(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * unit()
    }
}
