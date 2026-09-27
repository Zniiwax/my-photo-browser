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
    /// 实际用到第几张输入照片（含兜底时产生的副本）。
    public let sourceIndices: [Int]
    public let notes: [LayoutNoteKind]

    public init(
        kind: LayoutKind,
        canvasSize: CGSize,
        layers: [LayoutLayer],
        colors: [String: LayoutColor] = [:],
        sampledColors: Set<String> = [],
        geometry: [String: Double] = [:],
        tileRects: [CGRect] = [],
        sourceIndices: [Int] = [],
        notes: [LayoutNoteKind] = []
    ) {
        self.kind = kind
        self.canvasSize = canvasSize
        self.layers = layers
        self.colors = colors
        self.sampledColors = sampledColors
        self.geometry = geometry
        self.tileRects = tileRects
        self.sourceIndices = sourceIndices
        self.notes = notes
    }

    public var width: Int { Int(canvasSize.width.rounded()) }
    public var height: Int { Int(canvasSize.height.rounded()) }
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
