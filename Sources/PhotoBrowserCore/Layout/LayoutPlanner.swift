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
        sources: [CGImage],
        preview: Bool = false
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
        case .stitch:
            return stitch(options: options, sources: used, notes: notes, preview: preview)
        case .frame:
            return frame(options: options, sources: used, notes: notes)
        case .mixedPack:
            return mixedPack(options: options, sources: used, notes: notes, preview: preview)
        }
    }

    // MARK: - 08 横竖混拼

    /// 横图竖图一起拼：每张保持原比例，整组出一张。
    ///
    /// 「原图尺寸」模式下画布由排布结果决定，不套社交比例；超大画布会按硬上限等比缩小，
    /// 并在 `notes` 里说明。其余模式沿用 `ratio` + `canvasScale` 的画布规格。
    static func mixedPack(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind],
        preview: Bool
    ) -> LayoutPlan {
        let sizes = sources.map { CGSize(width: $0.width, height: $0.height) }
        var target: CGSize?
        if !options.packNativeSize {
            let base = options.canvas ?? options.ratio.pixelSize
                ?? CGSize(width: 1080, height: 1080)
            let scale = options.canvasScale.multiplier
            target = CGSize(
                width: max(1, (base.width * scale).rounded(.toNearestOrEven)),
                height: max(1, (base.height * scale).rounded(.toNearestOrEven)))
        }
        let geometry = MixedPackLayout.geometry(
            sourceSizes: sizes,
            targetSize: target,
            gap: options.packGap,
            padding: options.packPadding,
            native: options.packNativeSize,
            preview: preview)

        var resultNotes = notes
        if geometry.clamped { resultNotes.append(.clampedGeometry) }

        // 手动平移：只挪位置，不缩放（缩了就不是原图像素了，跟这个排版的初衷冲突）。
        // 落点同时写进 tileRects / tileBaseRects，界面就能像散落拼贴那样按到哪张拖哪张。
        let canvas = geometry.canvasSize
        var baseRects: [CGRect] = []
        var placedRects: [CGRect] = []
        let layers: [LayoutLayer] = geometry.placements.map { placement in
            let base = placement.rect
            let offset = options.tileOffsets[placement.index] ?? .zero
            let raw = ScatterTile.scaled(
                base: base, scale: 1, anchor: CGPoint(x: 0.5, y: 0.5),
                offset: offset, canvas: canvas)
            let rect = ScatterTile.clamped(raw, canvas: canvas)
            baseRects.append(base)
            placedRects.append(rect)
            return .photo(
                source: PhotoSource(index: placement.index),
                rect: rect,
                focus: CGPoint(x: 0.5, y: 0.5))
        }
        return LayoutPlan(
            kind: .mixedPack,
            canvasSize: canvas,
            layers: [.solid(rect: CGRect(origin: .zero, size: canvas), color: options.packBackground.color)] + layers,
            colors: ["bg_color": options.packBackground.color],
            geometry: [
                "gap_px": Double((options.packGap * canvas.width).rounded()),
                "rows": Double(geometry.rowCount),
                "scale": Double(geometry.effectiveScale)
            ],
            tileRects: placedRects,
            tileBaseRects: baseRects,
            sourceIndices: geometry.placements.map(\.index),
            notes: resultNotes)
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
            aspects: pool.map { source in
                let image = sources[source.index]
                let crop = source.crop?.intersection(
                    CGRect(x: 0, y: 0, width: image.width, height: image.height)) ?? CGRect(
                        x: 0, y: 0, width: image.width, height: image.height)
                return crop.width / max(1, crop.height)
            },
            canvasAspect: CGFloat(width) / max(1, CGFloat(height)),
            seed: options.seed,
            gap: Double(options.tileGap),
            margin: Double(options.margin))

        var placed: [CGRect] = []
        var basePlaced: [CGRect] = []
        let canvas = CGSize(width: width, height: height)
        for (index, box) in boxes.enumerated() {
            // 原始矩形：未缩放、未加位移。缩放和拖拽都以它为基准。
            let base = CGRect(
                x: pyRound(box.minX * CGFloat(width)),
                y: pyRound(box.minY * CGFloat(height)),
                width: pyRound(box.width * CGFloat(width)),
                height: pyRound(box.height * CGFloat(height)))
            // 捏合缩放：绕锚点缩放，缩放的是小图本身（导出也跟着变）。
            // 倍率上限跟着画布走 —— 小图不许比画布还大，否则整块露不出来。
            let upper = ScatterTile.upperScale(base: base, canvas: canvas)
            let scale = ScatterTile.clampedScale(options.tileScales[index] ?? 1, upper: upper)
            let anchor = options.tileAnchors[index] ?? CGPoint(x: 0.5, y: 0.5)
            let offset = options.tileOffsets[index] ?? .zero
            let raw = ScatterTile.scaled(
                base: base, scale: scale, anchor: anchor, offset: offset, canvas: canvas)
            // 小图始终完整落在画布内：超出就钉在边上。
            let rect = ScatterTile.clamped(raw, canvas: canvas)
            layers.append(.photo(
                source: pool[index],
                rect: rect,
                focus: options.focus(forSource: pool[index].index)))
            placed.append(rect)
            basePlaced.append(base)
        }

        return LayoutPlan(
            kind: .scatterCollage,
            canvasSize: canvas,
            layers: layers,
            geometry: [
                "tiles": Double(count),
                "seed": Double(options.seed),
                "gap": Double(options.tileGap),
                "margin": Double(options.margin),
                "dim": options.background == .photo ? Double(options.dim) : 0
            ],
            tileRects: placed,
            tileBaseRects: basePlaced,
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

    // MARK: - 07 长图拼接

    /// 长图拼接：几张照片竖着叠成一条长图。
    ///
    /// 每段保持自己的宽高比，不裁切 —— 所以这一族是「看全部」而不是「取景」。
    /// 画布的高度由照片张数决定，宽度固定 1080；总长超过上限时整张等比缩小。
    static func stitch(
        options: LayoutOptions,
        sources: [CGImage],
        notes: [LayoutNoteKind],
        preview: Bool
    ) -> LayoutPlan {
        let aspects = sources.map { image -> CGFloat in
            guard image.width > 0, image.height > 0 else { return 1 }
            return CGFloat(image.height) / CGFloat(image.width)
        }
        let geometry = StitchLayout.geometry(
            aspects: aspects,
            gap: options.stitchGap,
            scale: options.canvasScale.multiplier,
            preview: preview)
        let width = geometry.width
        let height = geometry.height

        var layers: [LayoutLayer] = [
            // 段与段之间的空隙露出这个底色。
            .solid(rect: CGRect(x: 0, y: 0, width: width, height: height), color: .paper)
        ]
        for cell in geometry.cells where sources.indices.contains(cell.index) {
            layers.append(.photo(
                source: PhotoSource(index: cell.index),
                rect: CGRect(x: 0, y: cell.y, width: width, height: cell.height),
                focus: options.focus(forSource: cell.index)))
        }

        return LayoutPlan(
            kind: .stitch,
            canvasSize: CGSize(width: width, height: height),
            layers: layers,
            colors: ["bg_color": .paper],
            geometry: [
                "stitch_width": Double(width),
                "stitch_height": Double(height),
                "stitch_gap": Double(geometry.gap),
                "stitch_cells": Double(geometry.cells.count)
            ],
            sourceIndices: geometry.cells.map(\.index),
            notes: notes)
    }

    // MARK: - 公共

    /// Python 的 `int(round(x))` 用的是银行家舍入，跟着它走才能和 skill 版对齐。
    static func pyRound(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 0 }
        return Int(value.rounded(.toNearestOrEven))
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

    /// 每张照片先按自己的宽高比定型，再放到错开的散点上。
    ///
    /// 返回相对画布的坐标（0–1）。`canvasAspect` 用来抵消画布本身的宽高比，
    /// 保证映射到像素画布后，每一格的宽高比仍然等于源照片。
    static func planTiles(
        aspects: [CGFloat],
        canvasAspect: CGFloat,
        seed: Int,
        gap: Double,
        margin: Double
    ) -> [CGRect] {
        guard !aspects.isEmpty else { return [] }
        var random = SeededRandom(seed: seed)
        let available = 1 - 2 * margin
        let safeCanvasAspect = max(0.2, canvasAspect)
        let count = aspects.count

        // 数量越多，单张面积越小；但始终按原比例塑形，不接受任意纵横槽位。
        let targetAreas: [Double] = [0.32, 0.20, 0.17, 0.14, 0.12, 0.10]
        let targetArea = available * available *
            targetAreas[min(count - 1, targetAreas.count - 1)]
        let anchorRows: [[(Double, Double)]] = [
            [(0.38, 0.36)],
            [(0.06, 0.05), (0.82, 0.88)],
            [(0.04, 0.05), (0.84, 0.25), (0.20, 0.84)],
            [(0.04, 0.04), (0.82, 0.10), (0.12, 0.78), (0.72, 0.82)],
            [(0.03, 0.03), (0.80, 0.04), (0.05, 0.48), (0.66, 0.46), (0.34, 0.86)],
            [(0.02, 0.03), (0.80, 0.02), (0.12, 0.34),
             (0.72, 0.34), (0.02, 0.82), (0.74, 0.78)]
        ]
        let anchors = anchorRows[min(count - 1, anchorRows.count - 1)]
        let jitter = min(0.035, max(0, gap) * 0.45)

        return aspects.enumerated().map { index, sourceAspect in
            let aspect = min(8, max(0.125, sourceAspect))
            let normalizedAspect = aspect / safeCanvasAspect
            let variance = random.uniform(0.94, 1.06)
            var width = sqrt(targetArea * variance * normalizedAspect)
            var height = targetArea * variance / max(1e-6, width)

            let maxExtent = available * 0.76
            if width > maxExtent {
                width = maxExtent
                height = width / normalizedAspect
            }
            if height > maxExtent {
                height = maxExtent
                width = height * normalizedAspect
            }

            let anchor = anchors[index % anchors.count]
            let anchorX = anchor.0 + random.uniform(-jitter, jitter)
            let anchorY = anchor.1 + random.uniform(-jitter, jitter)
            let x = margin + (available - width) * min(1, max(0, anchorX))
            let y = margin + (available - height) * min(1, max(0, anchorY))
            return CGRect(x: x, y: y, width: width, height: height)
        }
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
