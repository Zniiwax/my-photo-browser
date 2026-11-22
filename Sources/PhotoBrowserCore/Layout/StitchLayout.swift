import Foundation
import CoreGraphics

/// 长图拼接的几何：几张照片竖着叠成一条长图。
///
/// 每段保持自己的宽高比，**不裁切**；宽度固定 1080，高度由各段比例之和决定。
///
/// 长图有两个硬上限：单边最长多少像素、总共多少像素 —— 超出就整张等比缩小，
/// 保证不会生成画不出来的超长图（一张 1080×20000 的图，光栅化就能把内存吃穿）。
public enum StitchLayout {

    /// 宽度基准（1080 宽）。实际宽度还要受下面两个上限约束。
    public static let canvasWidth: CGFloat = 1080
    /// 宽度下限：再窄就没法看了。
    public static let minimumWidth: CGFloat = 160
    /// 导出时的单边长度上限（像素）。
    public static let exportEdge: CGFloat = 12000
    /// 导出时的总像素上限。
    public static let exportPixels: CGFloat = 12_000_000
    /// 预览时的单边长度上限（像素）。
    public static let previewEdge: CGFloat = 3600
    /// 预览时的总像素上限。
    public static let previewPixels: CGFloat = 2_500_000

    /// 一段：照片下标、纵向位置、高度。
    public struct Cell: Equatable, Sendable {
        public let index: Int
        public let y: Int
        public let height: Int
    }

    /// 算出来的长图几何。
    public struct Geometry: Equatable, Sendable {
        public let width: Int
        public let height: Int
        public let cells: [Cell]
        /// 段间距（像素）。
        public let gap: Int
    }

    /// 按照片比例算长图几何。
    ///
    /// - Parameters:
    ///   - aspects: 各张照片的高宽比（h / w）。
    ///   - gap: 段间距，以 1080 宽为基准的像素；实际按长图宽度等比缩放。
    ///   - scale: 尺寸档位（1× / 2×），乘在目标宽度上。
    ///   - preview: true = 预览尺寸（省内存），false = 导出尺寸。
    public static func geometry(
        aspects: [CGFloat],
        gap: CGFloat,
        scale: CGFloat = 1,
        preview: Bool = false
    ) -> Geometry {
        let safeAspects = aspects.map { $0 > 0 && $0.isFinite ? $0 : 1 }
        guard !safeAspects.isEmpty else {
            return Geometry(width: Int(canvasWidth), height: 1, cells: [], gap: 0)
        }
        let aspectTotal = max(0.0001, safeAspects.reduce(0, +))
        let count = safeAspects.count
        let gapBase = max(0, gap)

        // 宽度：不超过目标宽度，也不超过「最长边」和「总像素」两个上限允许的宽度。
        let edge = preview ? previewEdge : exportEdge
        let pixels = preview ? previewPixels : exportPixels
        let gapTotal = gapBase * CGFloat(count - 1)
        var width = min(
            canvasWidth * max(0.1, scale),
            (edge - gapTotal) / aspectTotal,
            (pixels / aspectTotal).squareRoot())
        width = max(minimumWidth, width.rounded())

        // 间距跟着宽度等比缩放：1080 宽时这个数就是真实间距。
        let realGap = Int((gapBase * (width / canvasWidth)).rounded())

        var cells: [Cell] = []
        var y = 0
        for (index, aspect) in safeAspects.enumerated() {
            let cellHeight = max(1, Int((width * aspect).rounded()))
            cells.append(Cell(index: index, y: y, height: cellHeight))
            y += cellHeight
            if index < count - 1 { y += realGap }
        }
        return Geometry(width: Int(width), height: max(1, y), cells: cells, gap: realGap)
    }
}
