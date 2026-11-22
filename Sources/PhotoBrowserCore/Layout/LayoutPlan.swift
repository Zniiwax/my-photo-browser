import Foundation
import CoreGraphics

/// 某一层要用到的源图，可以是整张，也可以是其中一块。
///
/// 「从同一张照片里截几块当小图」是靠 `crop` 表达的：
/// 底图和小图都是同一张源图的不同区域。
public struct PhotoSource: Sendable, Equatable {
    /// 在输入照片数组里的下标。
    public let index: Int
    /// 只取这张照片的一块（源像素坐标，原点在左上角）。nil = 整张。
    public let crop: CGRect?

    public init(index: Int, crop: CGRect? = nil) {
        self.index = index
        self.crop = crop
    }
}

/// 排版规划出来的一层。坐标是画布像素，原点在左上角（跟 Python 版一致）。
public enum LayoutLayer: Sendable, Equatable {
    /// 纯色块。
    case solid(rect: CGRect, color: LayoutColor)
    /// 把源图按 cover 方式裁进 `rect`。
    case photo(source: PhotoSource, rect: CGRect, focus: CGPoint)
    /// 同上，但先把底图压暗（散落拼贴）。
    case dimmedPhoto(source: PhotoSource, rect: CGRect, focus: CGPoint, amount: CGFloat)
    /// 竖向渐变（上 → 下）。
    case gradient(rect: CGRect, top: LayoutColor, bottom: LayoutColor)
}

/// 一次排版的完整规划：画布 + 按顺序绘制的图层 + 诊断信息。
///
/// 把「算」和「画」分开是为了能精确单测 —— 每一条几何结果都是整数，
/// 可以直接和 Python 版打印的 JSON 对齐。
public struct LayoutPlan: Sendable, Equatable {
    public let kind: LayoutKind
    public let canvasSize: CGSize
    public let layers: [LayoutLayer]
    /// 报告出来的颜色，键名沿用 Python 版的 JSON：`block_color` / `bg_color` / `band_color`。
    public let colors: [String: LayoutColor]
    /// 哪些颜色是自动取色来的（false = 用户指定）。
    public let sampledColors: Set<String>
    /// 版式专属的标量几何（`split` / `inset_px` / `top_h` / `gap_px` …），用来和 Python 版对齐。
    public let geometry: [String: Double]
    /// 散落拼贴的小图落点，顺序即绘制顺序。
    public let tileRects: [CGRect]
    /// 散落拼贴小图的「原始矩形」：未缩放、未加位移。
    ///
    /// 缩放的锚点和拖拽边界都要以它为基准 —— `tileRects` 里是缩放后的结果，
    /// 从那里反推不出原始矩形。
    public let tileBaseRects: [CGRect]
    /// 实际用到第几张输入照片（含兜底时产生的副本）。
    public let sourceIndices: [Int]
    /// 取色用的是哪一层（色块 / 底色 / 色带对应的那张照片）。
    /// 「在预览上点一下取色」要靠它把点击位置换回源图坐标。
    public let colorSourceLayerIndex: Int?
    /// 相框上的文字。画在所有图层之上。
    public let frameTexts: [FrameTextPlacement]
    /// 相框上的品牌标志。画在文字之前。
    public let frameLogos: [FrameLogoPlacement]
    /// 相框里贴的外部图片（手写贴纸等）。和标志同一层。
    public let frameStickers: [FrameStickerPlacement]
    /// 压在照片上的渐隐层（「图内叠加」那一族用它让白字可读）。
    public let frameScrim: FrameScrim?
    public let notes: [LayoutNoteKind]

    public init(
        kind: LayoutKind,
        canvasSize: CGSize,
        layers: [LayoutLayer],
        colors: [String: LayoutColor] = [:],
        sampledColors: Set<String> = [],
        geometry: [String: Double] = [:],
        tileRects: [CGRect] = [],
        tileBaseRects: [CGRect] = [],
        sourceIndices: [Int] = [],
        colorSourceLayerIndex: Int? = nil,
        frameTexts: [FrameTextPlacement] = [],
        frameLogos: [FrameLogoPlacement] = [],
        frameStickers: [FrameStickerPlacement] = [],
        frameScrim: FrameScrim? = nil,
        notes: [LayoutNoteKind] = []
    ) {
        self.kind = kind
        self.canvasSize = canvasSize
        self.layers = layers
        self.colors = colors
        self.sampledColors = sampledColors
        self.geometry = geometry
        self.tileRects = tileRects
        self.tileBaseRects = tileBaseRects
        self.sourceIndices = sourceIndices
        self.colorSourceLayerIndex = colorSourceLayerIndex
        self.frameTexts = frameTexts
        self.frameLogos = frameLogos
        self.frameStickers = frameStickers
        self.frameScrim = frameScrim
        self.notes = notes
    }

    public var width: Int { Int(canvasSize.width.rounded()) }
    public var height: Int { Int(canvasSize.height.rounded()) }

    /// 把画布上的一个点换算成「该从源图的哪一块取色」。
    ///
    /// 返回的是相对源图的坐标（0–1），以点击点为中心、边长为 `size` 的方块。
    /// 用一小块而不是单个像素：点在有细节或噪点的地方更稳。
    /// 点没落在用于取色的那张照片上时返回 nil。
    public func colorSampleRegion(
        atCanvasPoint point: CGPoint,
        sourceSizes: [CGSize],
        size: CGFloat = 0.08
    ) -> CGRect? {
        guard let index = colorSourceLayerIndex,
              layers.indices.contains(index),
              case let .photo(source, rect, focus) = layers[index],
              sourceSizes.indices.contains(source.index) else { return nil }

        guard let relative = CoverCrop.sourcePoint(
            forCanvasPoint: point,
            sourceSize: sourceSizes[source.index],
            in: rect,
            focus: focus) else { return nil }

        let side = min(max(size, 0.01), 1)
        let half = side / 2
        return CGRect(
            x: min(max(relative.x - half, 0), 1 - side),
            y: min(max(relative.y - half, 0), 1 - side),
            width: side,
            height: side)
    }

    /// 画布上的点落在哪张照片上，从上往下找（后面的图层画在上面）。
    ///
    /// 界面用它做「拖一下换裁切位置」的命中判断：拿到的是这一格的源图下标、
    /// 占的矩形和当前焦点，够算拖动后的新焦点。
    public func photoLayer(
        atCanvasPoint point: CGPoint
    ) -> (layerIndex: Int, source: PhotoSource, rect: CGRect, focus: CGPoint)? {
        for index in layers.indices.reversed() {
            switch layers[index] {
            case .photo(let source, let rect, let focus):
                if rect.contains(point) { return (index, source, rect, focus) }
            case .dimmedPhoto(let source, let rect, let focus, _):
                if rect.contains(point) { return (index, source, rect, focus) }
            case .solid, .gradient:
                continue
            }
        }
        return nil
    }

    /// 有没有哪张照片挪得动：源图比它占的那一格大，才有可以裁掉的余量。
    ///
    /// 内缩单图（画布跟照片同比）和相框都是「刚好放下」，没有可挪的余地。
    /// 界面据此决定要不要提示「拖一下调位置」—— 给一个拖不动的提示更糟。
    public func hasMovablePhoto(sourceSizes: [CGSize]) -> Bool {
        for layer in layers {
            let geometry: (source: PhotoSource, rect: CGRect, focus: CGPoint)?
            switch layer {
            case .photo(let s, let r, let f):
                geometry = (s, r, f)
            case .dimmedPhoto(let s, let r, let f, _):
                geometry = (s, r, f)
            case .solid, .gradient:
                geometry = nil
            }
            guard let geometry,
                  sourceSizes.indices.contains(geometry.source.index),
                  let placement = CoverCrop.placement(
                    sourceSize: sourceSizes[geometry.source.index],
                    in: geometry.rect,
                    focus: geometry.focus) else { continue }
            if placement.drawRect.width - geometry.rect.width > 0.5
                || placement.drawRect.height - geometry.rect.height > 0.5 {
                return true
            }
        }
        return false
    }

    /// 这一层是不是散落拼贴的小图：拿矩形和 `tileRects` 对照，是的话给出小图下标。
    ///
    /// 图层顺序是「底图 → 小图…」，光看图层下标分不出底图和第一张小图，
    /// 而拖动时要区分（小图能挪，底图只铺满画布）。
    public func tileIndex(forRect rect: CGRect) -> Int? {
        tileRects.firstIndex(of: rect)
    }
}

/// 渲染结果。
public struct LayoutRenderResult: @unchecked Sendable {
    public let image: CGImage
    public let plan: LayoutPlan

    public init(image: CGImage, plan: LayoutPlan) {
        self.image = image
        self.plan = plan
    }
}
