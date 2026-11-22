import Foundation
import CoreGraphics

/// 散落拼贴里一张小图的缩放几何。
///
/// 小图可以单独缩放（触控板捏合），缩放的是**小图本身**，直接影响导出的成品。
/// 缩放围绕一个「锚点」进行：锚点是小图内的归一化位置（0–1），
/// 缩放前后这个点对应的画面绝对位置不变 —— 也就是捏哪儿哪儿不动。
///
/// 这套几何在规划层（算最终矩形）和界面层（算手势落点）共用，
/// 所以画面和手势算出来的坐标始终一致，不会出现「捏一下小图就跳位」。
public enum ScatterTile {

    /// 最小倍率。再小就看不清了。
    public static let minScale: CGFloat = 0.4
    /// 最大倍率。再大会盖住别的图。
    public static let maxScale: CGFloat = 2.6

    /// 按倍率与锚点算出小图最终矩形（**未**钳制到画布内）。
    ///
    /// 锚点绝对位置 P = 未缩放小图的左上角 + a × (小图尺寸)，
    /// 新左上角 = P − a × (小图尺寸 × 新倍率)。
    ///
    /// - Parameters:
    ///   - base: 未缩放、未加位移的小图矩形（画布像素）。
    ///   - scale: 倍率，1 = 原大小。
    ///   - anchor: 锚点，小图内的归一化位置。
    ///   - offset: 手动位移，按画布宽高的比例。
    ///   - canvas: 画布尺寸。
    public static func scaled(
        base: CGRect,
        scale: CGFloat,
        anchor: CGPoint,
        offset: CGPoint,
        canvas: CGSize
    ) -> CGRect {
        let size = CGSize(width: base.width * scale, height: base.height * scale)
        let origin = CGPoint(
            x: base.minX + offset.x * canvas.width,
            y: base.minY + offset.y * canvas.height)
        let anchorPoint = CGPoint(
            x: origin.x + base.width * anchor.x,
            y: origin.y + base.height * anchor.y)
        return CGRect(
            x: anchorPoint.x - size.width * anchor.x,
            y: anchorPoint.y - size.height * anchor.y,
            width: size.width,
            height: size.height)
    }

    /// 钳制到画布内。小图必须整块留在画布里，超出就钉在边上。
    public static func clamped(_ rect: CGRect, canvas: CGSize) -> CGRect {
        CGRect(
            x: min(max(rect.minX, 0), max(0, canvas.width - rect.width)),
            y: min(max(rect.minY, 0), max(0, canvas.height - rect.height)),
            width: rect.width,
            height: rect.height)
    }

    /// 反解：钳制之后的矩形对应哪个位移。
    ///
    /// 钳制会把小图钉在边上，这时存的位移和画面对不上 ——
    /// 把钳制结果反解回位移写进状态，两者就对齐了。
    public static func offset(
        forClamped rect: CGRect,
        base: CGRect,
        scale: CGFloat,
        anchor: CGPoint,
        canvas: CGSize
    ) -> CGPoint {
        let shiftX = base.width * anchor.x * (1 - scale)
        let shiftY = base.height * anchor.y * (1 - scale)
        return CGPoint(
            x: (rect.minX - base.minX - shiftX) / canvas.width,
            y: (rect.minY - base.minY - shiftY) / canvas.height)
    }

    /// 拖拽边界：缩放后的小图要能整块留在画布内。
    ///
    /// 小图左上角 = base + offset × 画布尺寸 + base 尺寸 × 锚点 × (1 − 倍率)，
    /// 由此反解出 offset 的合法区间。
    public static func offsetLimits(
        base: CGRect,
        scale: CGFloat,
        anchor: CGPoint,
        canvas: CGSize
    ) -> (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        let shiftX = base.width * anchor.x * (1 - scale)
        let shiftY = base.height * anchor.y * (1 - scale)
        return (
            minX: (-base.minX - shiftX) / canvas.width,
            maxX: (canvas.width - base.width * scale - base.minX - shiftX) / canvas.width,
            minY: (-base.minY - shiftY) / canvas.height,
            maxY: (canvas.height - base.height * scale - base.minY - shiftY) / canvas.height)
    }

    /// 缩放上限：小图不许超过画布本身，否则会盖住别的图。
    public static func upperScale(base: CGRect, canvas: CGSize) -> CGFloat {
        let fit = min(
            canvas.width / max(1, base.width),
            canvas.height / max(1, base.height))
        return max(minScale, min(maxScale, fit))
    }

    /// 把倍率夹进合法区间。
    public static func clampedScale(_ value: CGFloat, upper: CGFloat) -> CGFloat {
        min(max(value, minScale), max(minScale, upper))
    }

    /// 捏合中心换算成小图「原始矩形」内的归一化位置，作为缩放锚点。
    ///
    /// `base` 是未缩放、未加位移的原始矩形，所以要先换算回原始坐标系。
    public static func anchor(
        atCanvasPoint point: CGPoint,
        base: CGRect,
        offset: CGPoint,
        canvas: CGSize
    ) -> CGPoint {
        let originX = base.minX + offset.x * canvas.width
        let originY = base.minY + offset.y * canvas.height
        let x = base.width > 0 ? (point.x - originX) / base.width : 0.5
        let y = base.height > 0 ? (point.y - originY) / base.height : 0.5
        return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}
