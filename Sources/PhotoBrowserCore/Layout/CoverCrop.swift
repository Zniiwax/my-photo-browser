import Foundation
import CoreGraphics

/// 「等比放大铺满 + 按焦点裁切」的几何。
///
/// 渲染和「在预览上点一下取色」用的是同一套数字 —— 抽成一份，
/// 免得两处各算一遍导致取色点偏掉。
public enum CoverCrop {

    /// 源图铺进目标矩形之后的实际绘制位置（画布坐标）与缩放比。
    public struct Placement: Sendable, Equatable {
        public let drawRect: CGRect
        public let scale: CGFloat

        public init(drawRect: CGRect, scale: CGFloat) {
            self.drawRect = drawRect
            self.scale = scale
        }
    }

    /// 铺满算法：`scale` 取两轴所需缩放的较大者，再按 `focus` 决定裁哪一头。
    public static func placement(
        sourceSize: CGSize,
        in rect: CGRect,
        focus: CGPoint
    ) -> Placement? {
        guard sourceSize.width >= 1, sourceSize.height >= 1,
              rect.width >= 1, rect.height >= 1 else { return nil }

        let scale = max(rect.width / sourceSize.width, rect.height / sourceSize.height)
        let drawWidth = max(rect.width, (sourceSize.width * scale).rounded(.toNearestOrEven))
        let drawHeight = max(rect.height, (sourceSize.height * scale).rounded(.toNearestOrEven))
        let left = ((drawWidth - rect.width) * focus.x).rounded(.toNearestOrEven)
        let top = ((drawHeight - rect.height) * focus.y).rounded(.toNearestOrEven)

        return Placement(
            drawRect: CGRect(
                x: rect.minX - left,
                y: rect.minY - top,
                width: drawWidth,
                height: drawHeight),
            scale: scale)
    }

    /// 画布上的一个点映射回源图的相对坐标（0–1）。点落在可见范围外时返回 nil。
    public static func sourcePoint(
        forCanvasPoint point: CGPoint,
        sourceSize: CGSize,
        in rect: CGRect,
        focus: CGPoint
    ) -> CGPoint? {
        guard rect.contains(point),
              let placement = placement(sourceSize: sourceSize, in: rect, focus: focus),
              placement.scale > 0 else { return nil }

        let x = (point.x - placement.drawRect.minX) / placement.scale / sourceSize.width
        let y = (point.y - placement.drawRect.minY) / placement.scale / sourceSize.height
        guard x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    /// 把图在 `rect` 里拖 `delta` 个画布像素之后，焦点该变成多少。
    ///
    /// 「拖动照片」和「改焦点」是同一件事的两种说法：往右拖 = 焦点往左走。
    /// 某个方向没有可裁的余地（图刚好铺满）时，那条轴原样不动 —— 拖了也不该有反应。
    /// 结果夹在 0–1，拖到头就停住。
    public static func shiftedFocus(
        from focus: CGPoint,
        byCanvasDelta delta: CGSize,
        sourceSize: CGSize,
        in rect: CGRect
    ) -> CGPoint {
        guard let placement = placement(sourceSize: sourceSize, in: rect, focus: focus) else {
            return focus
        }
        var next = focus
        let overflowX = placement.drawRect.width - rect.width
        if overflowX > 0.5 {
            next.x = min(max(focus.x - delta.width / overflowX, 0), 1)
        }
        let overflowY = placement.drawRect.height - rect.height
        if overflowY > 0.5 {
            next.y = min(max(focus.y - delta.height / overflowY, 0), 1)
        }
        return next
    }
}
