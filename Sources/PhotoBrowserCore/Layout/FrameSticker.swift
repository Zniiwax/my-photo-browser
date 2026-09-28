import Foundation
import CoreGraphics

/// 往相框里贴一张外部图片：手写贴纸、签名、印章……都是这一种。
///
/// 素材由调用方负责准备（抠图、裁边都在 `HandwritingMatte` 里做完），这里只描述
/// 「贴哪张、摆哪儿、多大、什么颜色」。摆放复用相框的锚点系统，所以「右下角留白里」
/// 这种要求在横图竖图上都成立。
public struct LayoutSticker: Sendable, Equatable {
    /// 素材标识。渲染时拿它去 `stickers` 表里取图（本地文件路径就够用）。
    public var id: String
    /// 素材宽高比（宽 ÷ 高）。选素材时量好，规划层就不用碰像素。
    public var aspect: CGFloat
    /// 摆哪儿：先选一条带，再决定带内位置。
    public var anchor: FrameAnchor
    /// 高度，占参考长度的比例（宽度 = 高度 × `aspect`）。
    public var size: CGFloat
    /// 染色。nil = 用素材本来的颜色（抠图出来是黑的）。
    public var tint: LayoutColor?
    public var opacity: CGFloat
    public var rotation: CGFloat

    public init(
        id: String,
        aspect: CGFloat,
        anchor: FrameAnchor = .bottom(.center),
        size: CGFloat = 0.1,
        tint: LayoutColor? = nil,
        opacity: CGFloat = 1,
        rotation: CGFloat = 0
    ) {
        self.id = id
        self.aspect = aspect
        self.anchor = anchor
        self.size = size
        self.tint = tint
        self.opacity = opacity
        self.rotation = rotation
    }
}

/// 贴纸最终落在哪儿。
public struct FrameStickerPlacement: Sendable, Equatable {
    public var id: String
    /// 未旋转时画进这个框，绕框心旋转。
    public var rect: CGRect
    public var tint: LayoutColor?
    public var opacity: CGFloat
    public var rotation: CGFloat

    public init(
        id: String,
        rect: CGRect,
        tint: LayoutColor?,
        opacity: CGFloat = 1,
        rotation: CGFloat = 0
    ) {
        self.id = id
        self.rect = rect
        self.tint = tint
        self.opacity = opacity
        self.rotation = rotation
    }

    /// 转完之后的轴对齐外框。体检和画布边界判断看的是这个。
    public var visualRect: CGRect {
        guard rotation != 0 else { return rect }
        if abs(rotation.truncatingRemainder(dividingBy: 180)) == 90 {
            return CGRect(
                x: rect.midX - rect.height / 2,
                y: rect.midY - rect.width / 2,
                width: rect.height,
                height: rect.width)
        }
        let angle = rotation * .pi / 180
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ].map { point -> CGPoint in
            let dx = point.x - rect.midX
            let dy = point.y - rect.midY
            return CGPoint(
                x: rect.midX + dx * cos(angle) - dy * sin(angle),
                y: rect.midY + dx * sin(angle) + dy * cos(angle))
        }
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        return CGRect(
            x: xs.min() ?? rect.minX, y: ys.min() ?? rect.minY,
            width: (xs.max() ?? rect.maxX) - (xs.min() ?? rect.minX),
            height: (ys.max() ?? rect.maxY) - (ys.min() ?? rect.minY))
    }
}
