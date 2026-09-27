import Foundation
import CoreGraphics

/// 一行文字最终落在哪儿。坐标是画布像素。
public struct FrameTextPlacement: Sendable, Equatable {
    public var string: String
    /// 锚点。`align` 决定文字相对这个点的位置。
    public var anchorPoint: CGPoint
    public var align: FrameAnchor.Align
    public var pointSize: CGFloat
    public var role: FrameFontRole
    public var weight: FrameWeight
    public var color: LayoutColor
    /// 字距，像素。
    public var tracking: CGFloat
    public var rotation: CGFloat

    public init(
        string: String,
        anchorPoint: CGPoint,
        align: FrameAnchor.Align,
        pointSize: CGFloat,
        role: FrameFontRole,
        weight: FrameWeight,
        color: LayoutColor,
        tracking: CGFloat,
        rotation: CGFloat
    ) {
        self.string = string
        self.anchorPoint = anchorPoint
        self.align = align
        self.pointSize = pointSize
        self.role = role
        self.weight = weight
        self.color = color
        self.tracking = tracking
        self.rotation = rotation
    }
}

/// 一次相框合成的结果：画布、底色、照片落在哪、以及所有文字的位置。
public struct FrameComposition: Sendable, Equatable {
    public var canvasSize: CGSize
    public var background: LayoutColor
    public var photoRect: CGRect
    public var texts: [FrameTextPlacement]

    /// 实际写出来的行数（取不到值的行不会出现）。
    public var lineCount: Int { texts.count }
}

/// 把「模板 + 拍摄信息 + 照片尺寸」算成一份具体几何。
///
/// 纯计算，不碰像素 —— 所以每个数字都能单测。
public enum FrameComposer {

    public static func compose(
        template: FrameTemplate,
        info: FrameInfo,
        photoWidth: Int,
        photoHeight: Int,
        marginScale: CGFloat = 1
    ) -> FrameComposition {
        let width = max(1, photoWidth)
        let height = max(1, photoHeight)
        let reference = frameLayoutReference(photoWidth: width, photoHeight: height)
        let scale = max(0, marginScale)

        let pad = FramePadding(
            top: (template.padding.top * reference * scale).rounded(),
            right: (template.padding.right * reference * scale).rounded(),
            bottom: (template.padding.bottom * reference * scale).rounded(),
            left: (template.padding.left * reference * scale).rounded())

        let canvas = CGSize(
            width: CGFloat(width) + pad.left + pad.right,
            height: CGFloat(height) + pad.top + pad.bottom)
        let photoRect = CGRect(
            x: pad.left, y: pad.top,
            width: CGFloat(width), height: CGFloat(height))

        var texts: [FrameTextPlacement] = []
        for (element, string) in resolvedElements(template: template, info: info) {
            let pointSize = element.size * reference * scale
            let anchor = resolveAnchor(
                element.anchor,
                canvas: canvas,
                pad: pad,
                reference: reference,
                scale: scale,
                extraDy: groupOffset(for: element, in: template, info: info, reference: reference, scale: scale))
            texts.append(FrameTextPlacement(
                string: string,
                anchorPoint: anchor.point,
                align: anchor.align,
                pointSize: pointSize,
                role: element.role,
                weight: element.weight,
                color: element.color,
                tracking: element.tracking * pointSize,
                rotation: element.rotation))
        }

        return FrameComposition(
            canvasSize: canvas,
            background: template.background,
            photoRect: photoRect,
            texts: texts)
    }

    // MARK: - 文字解析

    /// 把模板里的文字元素解析成可画的字符串。取不到值的整行丢掉。
    static func resolvedElements(
        template: FrameTemplate,
        info: FrameInfo
    ) -> [(FrameTextElement, String)] {
        template.elements.compactMap { element in
            guard case let .text(text) = element else { return nil }
            let string: String?
            if !text.fields.isEmpty {
                string = FrameToken.resolveExif(text.fields, info: info, labeled: text.labeled)
            } else if let content = text.content {
                string = FrameToken.resolve(content, info: info)
            } else {
                string = nil
            }
            guard var value = string else { return nil }
            if text.uppercased { value = value.uppercased() }
            return (text, value)
        }
    }

    // MARK: - 同组成组居中

    /// 同一个 `group` 里的行当成一个整体，在它们共同的锚点处垂直居中。
    ///
    /// 这样定焦机（没有镜头信息）不会只剩一行歪在一边；某一行取不到值时，
    /// 其余行会自动重新居中。
    static func groupOffset(
        for element: FrameTextElement,
        in template: FrameTemplate,
        info: FrameInfo,
        reference: CGFloat,
        scale: CGFloat
    ) -> CGFloat {
        guard let group = element.group else { return 0 }
        let lines = resolvedElements(template: template, info: info)
            .filter { $0.0.group == group }
        guard lines.count > 1 else { return 0 }

        let heights = lines.map { max(1, $0.0.size * reference * scale) * 1.6 }
        let total = heights.reduce(0, +)

        var cursor = -total / 2
        for (index, line) in lines.enumerated() {
            let offset = cursor + heights[index] / 2
            if line.0 == element { return offset }
            cursor += heights[index]
        }
        return 0
    }

    // MARK: - 锚点

    /// 把锚点换算成画布上的具体坐标。
    ///
    /// 左右两条带比较特殊：内容（通常是竖排文字）在窄条里横向居中，
    /// 纵向用 0–1 直接铺满整张画布的高度。
    static func resolveAnchor(
        _ anchor: FrameAnchor,
        canvas: CGSize,
        pad: FramePadding,
        reference: CGFloat,
        scale: CGFloat,
        extraDy: CGFloat = 0
    ) -> (point: CGPoint, align: FrameAnchor.Align) {
        let inset = anchor.inset * reference * scale
        let dx = anchor.dx * reference * scale
        let dy = anchor.dy * reference * scale + extraDy

        if anchor.region == .left || anchor.region == .right {
            let bandLeft: CGFloat = anchor.region == .left ? 0 : canvas.width - pad.right
            let bandWidth: CGFloat = anchor.region == .left ? pad.left : pad.right
            let horizontal: CGFloat
            switch anchor.align {
            case .start: horizontal = 0.3
            case .center: horizontal = 0.5
            case .end: horizontal = 0.7
            }
            let vertical = verticalFraction(anchor.position, start: 0.12, end: 0.88)
            return (
                CGPoint(
                    x: bandLeft + bandWidth * horizontal + dx,
                    y: canvas.height * vertical + dy),
                .center)
        }

        let bandTop: CGFloat
        let bandHeight: CGFloat
        switch anchor.region {
        case .top:
            bandTop = 0
            bandHeight = pad.top
        case .bottom:
            bandTop = canvas.height - pad.bottom
            bandHeight = pad.bottom
        case .full, .left, .right:
            bandTop = 0
            bandHeight = canvas.height
        }

        let vertical = verticalFraction(anchor.position, start: 0.32, end: 0.68)
        let y = bandTop + bandHeight * vertical + dy

        let x: CGFloat
        let align: FrameAnchor.Align
        switch anchor.align {
        case .start:
            x = inset
            align = .start
        case .center:
            x = canvas.width / 2
            align = .center
        case .end:
            x = canvas.width - inset
            align = .end
        }
        return (CGPoint(x: x + dx, y: y), align)
    }

    private static func verticalFraction(
        _ position: FrameAnchor.Position,
        start: CGFloat,
        end: CGFloat
    ) -> CGFloat {
        switch position {
        case .start: return start
        case .center: return 0.5
        case .end: return end
        case .at(let value): return value
        }
    }
}
