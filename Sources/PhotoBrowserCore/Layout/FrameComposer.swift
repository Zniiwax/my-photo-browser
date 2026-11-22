import Foundation
import CoreGraphics
import CoreText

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
    /// 不透明度 0–1。
    public var opacity: CGFloat
    /// 落在哪条带上。避让逻辑只看下留白那条。
    public var region: FrameAnchor.Region
    /// 同组标记。同组的几行是当成一个整体垂直居中的，避让时整组一起挪。
    public var group: String?

    public init(
        string: String,
        anchorPoint: CGPoint,
        align: FrameAnchor.Align,
        pointSize: CGFloat,
        role: FrameFontRole,
        weight: FrameWeight,
        color: LayoutColor,
        tracking: CGFloat,
        rotation: CGFloat,
        opacity: CGFloat = 1,
        region: FrameAnchor.Region = .bottom,
        group: String? = nil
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
        self.opacity = opacity
        self.region = region
        self.group = group
    }
}

/// 一次相框合成的结果：画布、底色、照片落在哪、以及所有标志与文字的位置。
public struct FrameComposition: Sendable, Equatable {
    public var canvasSize: CGSize
    public var background: LayoutColor
    public var photoRect: CGRect
    public var texts: [FrameTextPlacement]
    public var logos: [FrameLogoPlacement]
    /// 贴进来的外部图片（手写贴纸等）。
    public var stickers: [FrameStickerPlacement]
    /// 压在照片上的渐隐层（只有「图内叠加」那一族有）。
    public var scrim: FrameScrim?

    /// 实际写出来的行数（取不到值的行不会出现）。
    public var lineCount: Int { texts.count }
    /// 实际画出来的标志数（品牌匹配不上、或缺少对应形态时为 0）。
    public var logoCount: Int { logos.count }
    public var stickerCount: Int { stickers.count }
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
        marginScale: CGFloat = 1,
        logos: FrameLogoRegistry = .bundled,
        sticker: LayoutSticker? = nil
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

        // 先解析标志：一是要算它们的落点，二是变体可能声明「我已经含了机型」，
        // 那就要把模板里重复的那行文字抑制掉。
        let brand = logos.brand(forCameraMake: info.cameraMake)
        var resolvedLogos: [(element: FrameLogoElement, variant: FrameLogoVariant)] = []
        var covered: Set<String> = []
        if let brand {
            for element in template.elements {
                guard case let .logo(logo) = element,
                      let variant = brand.variant(
                        named: logo.variantID, kind: logo.kind,
                        strict: logo.strict, cameraModel: info.cameraModel)
                else { continue }
                resolvedLogos.append((logo, variant))
                covered.formUnion(variant.covers)
            }
        }

        // 双标模板：两个标志只画出来一个时，剩下的那个换到 soloAnchor 的位置，
        // 而不是孤零零地留在半边。
        let solo = resolvedLogos.count == 1
            && template.elements.contains { $0.soloAnchor != nil }

        var placements: [FrameLogoPlacement] = []
        for (logo, variant) in resolvedLogos {
            let effectiveAnchor = logo.anchor.applying(solo ? logo.soloAnchor : nil)
            let placed = placeImage(
                anchor: effectiveAnchor,
                height: logo.size * reference * scale * variant.heightFactor,
                aspect: variant.aspect,
                rotation: 0,
                canvas: canvas, pad: pad, reference: reference, scale: scale)
            placements.append(FrameLogoPlacement(
                asset: variant.asset,
                rect: placed.rect,
                tint: tint(for: logo, variant: variant),
                opacity: logo.opacity,
                rotation: placed.rotation,
                region: effectiveAnchor.region))
        }

        // 贴纸。摆放走的是和标志同一个函数，所以贴纸在横图竖图上的行为是一致的。
        var stickers: [FrameStickerPlacement] = []
        if let sticker {
            let placed = placeImage(
                anchor: sticker.anchor,
                height: sticker.size * reference * scale,
                aspect: sticker.aspect,
                rotation: sticker.rotation,
                canvas: canvas, pad: pad, reference: reference, scale: scale)
            stickers.append(FrameStickerPlacement(
                id: sticker.id,
                rect: placed.rect,
                tint: sticker.tint,
                opacity: sticker.opacity,
                rotation: placed.rotation))
        }

        var texts: [FrameTextPlacement] = []
        for (element, string) in resolvedElements(template: template, info: info, suppressed: covered) {
            // 双标模板里「另一个标志没出现」时，这行的锚点会跟着换 ——
            // 避让要看的是换过之后的带子，所以用同一个锚点算。
            let effectiveAnchor = element.anchor.applying(solo ? element.soloAnchor : nil)
            let anchor = resolveAnchor(
                effectiveAnchor,
                canvas: canvas,
                pad: pad,
                reference: reference,
                scale: scale,
                extraDy: groupOffset(
                    for: element, in: template, info: info,
                    reference: reference, scale: scale, suppressed: covered))
            texts.append(FrameTextPlacement(
                string: string,
                anchorPoint: anchor.point,
                align: anchor.align,
                pointSize: element.size * reference * scale,
                role: element.role,
                weight: element.weight,
                color: element.color,
                tracking: element.tracking * element.size * reference * scale,
                rotation: element.rotation,
                opacity: element.opacity,
                region: effectiveAnchor.region,
                group: element.group))
        }

        // 标志和文字贴太近时把两者分开 —— 见 `separateFrameLogos`。
        separateFrameLogos(
            logos: &placements,
            texts: &texts,
            canvas: canvas,
            reference: reference)

        return FrameComposition(
            canvasSize: canvas,
            background: template.background,
            photoRect: photoRect,
            texts: texts,
            logos: placements,
            stickers: stickers,
            scrim: template.scrim)
    }

    // MARK: - 标志与文字避让

    /// 标志和文字贴太近时把两者分开。
    ///
    /// 相框模板是按「品牌字标」排的，字标又宽又矮；换成 Apple 这种竖高图形标志后，
    /// 同样尺寸要高出一大截，不处理就会压到底下那行参数文字上。
    ///
    /// 留白放大之后尤其明显：带子变高，标志不再被压缩进带子里，
    /// 于是正好压在下留白那行字上（`bar-exif` 的参数行、`bar-id` 的镜头行最明显）。
    ///
    /// 规则：**谁在下面谁让**——
    ///
    /// - 标志在上面（中心比文字高）：文字先往下挪，挪到底了再把标志往上顶。
    /// - 标志在下面：标志先往下挪，挪到底了再把文字往上顶。
    ///
    /// 同组的几行会**整组一起挪** —— 组内是垂直居中的一整块，
    /// 只挪其中一行会把那块的居中关系弄歪。
    static func separateFrameLogos(
        logos: inout [FrameLogoPlacement],
        texts: inout [FrameTextPlacement],
        canvas: CGSize,
        reference: CGFloat
    ) {
        let gap = max(6, reference * 0.018)
        let bottomMargin = reference * 0.004

        for logoIndex in logos.indices {
            // 只有下留白那条带上的标志会跟参数行挤在一起；转了 90° 的也不参与。
            guard logos[logoIndex].rotation == 0, logos[logoIndex].region == .bottom else { continue }

            for textIndex in texts.indices {
                guard texts[textIndex].rotation == 0, texts[textIndex].region == .bottom else { continue }

                let text = texts[textIndex]
                let metrics = measure(text)
                guard metrics.width > 0 else { continue }

                let textLeft: CGFloat
                switch text.align {
                case .start: textLeft = text.anchorPoint.x
                case .center: textLeft = text.anchorPoint.x - metrics.width / 2
                case .end: textLeft = text.anchorPoint.x - metrics.width
                }
                let textRight = textLeft + metrics.width
                let textTop = text.anchorPoint.y - metrics.height / 2
                let textBottom = text.anchorPoint.y + metrics.height / 2

                let logo = logos[logoIndex]
                // 两个矩形没交叠就没什么要避让的。
                guard logo.rect.maxX > textLeft, logo.rect.minX < textRight,
                      logo.rect.maxY > textTop, logo.rect.minY < textBottom else { continue }

                if logo.rect.midY <= text.anchorPoint.y {
                    // 标志在上：文字往下挪，文字到底了再把标志往上顶。
                    var shift = logo.rect.maxY + gap - textTop
                    let room = canvas.height - textBottom - bottomMargin
                    let down = min(shift, max(0, room))
                    if down > 0 {
                        shiftLines(&texts, group: text.group, index: textIndex, dy: down)
                    }
                    shift -= down
                    if shift > 0 {
                        var rect = logos[logoIndex].rect
                        rect.origin.y = max(0, rect.origin.y - shift)
                        logos[logoIndex].rect = rect
                    }
                } else {
                    // 标志在下：标志往下挪，标志到底了再把文字往上顶。
                    var shift = textBottom + gap - logo.rect.minY
                    let room = canvas.height - logo.rect.maxY - bottomMargin
                    let down = min(shift, max(0, room))
                    if down > 0 {
                        var rect = logos[logoIndex].rect
                        rect.origin.y += down
                        logos[logoIndex].rect = rect
                    }
                    shift -= down
                    if shift > 0 {
                        shiftLines(&texts, group: text.group, index: textIndex, dy: -shift)
                    }
                }
            }
        }
    }

    /// 把一行文字（或它所在的整组）一起往下挪 `dy`。
    ///
    /// 同组的几行在锚点处是垂直居中的一个整体，所以要整组挪；
    /// 不成组的行只挪它自己。
    private static func shiftLines(
        _ texts: inout [FrameTextPlacement],
        group: String?,
        index: Int,
        dy: CGFloat
    ) {
        guard let group else {
            texts[index].anchorPoint.y += dy
            return
        }
        for position in texts.indices where texts[position].group == group {
            texts[position].anchorPoint.y += dy
        }
    }

    /// 量一行字的实际尺寸：宽和高。
    ///
    /// 高取 `ascent + descent`（整行的高度），不是字号的近似值 ——
    /// 避让判断要按真实占位算，不然行与行贴得近一点就判不出来。
    static func measure(_ text: FrameTextPlacement) -> (width: CGFloat, height: CGFloat) {
        let font = LayoutRenderer.frameFont(role: text.role, size: text.pointSize, weight: text.weight)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        if text.tracking != 0 { attributes[kCTKernAttributeName] = text.tracking }
        guard let attributed = CFAttributedStringCreate(
                nil, text.string as CFString, attributes as CFDictionary) else {
            return (0, text.pointSize)
        }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return (width, max(1, ascent + descent))
    }

    // MARK: - 文字解析

    /// 把模板里的文字元素解析成可画的字符串。取不到值的整行丢掉。
    static func resolvedElements(
        template: FrameTemplate,
        info: FrameInfo,
        suppressed: Set<String> = []
    ) -> [(FrameTextElement, String)] {
        template.elements.compactMap { element in
            guard case let .text(text) = element else { return nil }
            let string: String?
            if !text.fields.isEmpty {
                string = FrameToken.resolveExif(text.fields, info: info, labeled: text.labeled)
            } else if let content = text.content {
                string = FrameToken.resolve(content, info: info, suppressed: suppressed)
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
        scale: CGFloat,
        suppressed: Set<String> = []
    ) -> CGFloat {
        guard let group = element.group else { return 0 }
        let lines = resolvedElements(template: template, info: info, suppressed: suppressed)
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

    // MARK: - 标志染色

    /// 标志怎么染色。
    ///
    /// - 锁色的标志（徕卡红点）保留原色，不动。
    /// - 模板指定了颜色就听模板的。
    /// - 否则用变体自带的标志色（佳能红、索尼 α 橙），没有就用接近黑的默认色。
    static func tint(for element: FrameLogoElement, variant: FrameLogoVariant) -> LayoutColor? {
        guard !variant.colorLocked else { return nil }
        return element.color ?? variant.color ?? .frameLogoTint
    }

    // MARK: - 锚点

    /// 一条带的可画范围。上下带是画布宽 × 该侧留白高，左右带是该侧留白宽 × 画布高，
    /// 整张照片就是画布本身。
    static func bandRect(
        for region: FrameAnchor.Region,
        canvas: CGSize,
        pad: FramePadding
    ) -> CGRect {
        switch region {
        case .top:
            return CGRect(x: 0, y: 0, width: canvas.width, height: pad.top)
        case .bottom:
            return CGRect(
                x: 0, y: canvas.height - pad.bottom,
                width: canvas.width, height: pad.bottom)
        case .left:
            return CGRect(x: 0, y: 0, width: pad.left, height: canvas.height)
        case .right:
            return CGRect(
                x: canvas.width - pad.right, y: 0,
                width: pad.right, height: canvas.height)
        case .full:
            return CGRect(origin: .zero, size: canvas)
        }
    }

    /// 等比缩到 `limit` 里需要乘的系数；本来就放得下就是 1。
    static func shrinkFactor(width: CGFloat, height: CGFloat, into limit: CGRect) -> CGFloat {
        guard width > 0, height > 0, limit.width > 0, limit.height > 0 else { return 1 }
        return min(1, limit.width / width, limit.height / height)
    }

    /// 一张图摆在哪儿。标志和贴纸共用 —— 两边的规则必须一致，不然同一个位置
    /// 换个元素类型就跳一下。
    ///
    /// 规则：横向按对齐方式贴着锚点、纵向以锚点为中心；竖条里的横向长条转 90° 顺着条子读；
    /// 最后整体收进画布，不许出格。
    static func placeImage(
        anchor: FrameAnchor,
        height: CGFloat,
        aspect: CGFloat,
        rotation: CGFloat,
        canvas: CGSize,
        pad: FramePadding,
        reference: CGFloat,
        scale: CGFloat
    ) -> (rect: CGRect, rotation: CGFloat) {
        let resolved = resolveAnchor(
            anchor, canvas: canvas, pad: pad, reference: reference, scale: scale)
        let band = bandRect(for: anchor.region, canvas: canvas, pad: pad)
        // 竖条只有画布的十分之一出头宽，横向字标躺着放必然撑破条子 ——
        // 转 90° 顺着条子读，这才是竖排模板的本意（参考实现也是这么做的）。
        let inStrip = anchor.region == .left || anchor.region == .right
        let rotation = inStrip && aspect > 1.6 && rotation == 0 ? 90 : rotation

        let width = height * aspect
        var footprint = rotation == 0
            ? CGSize(width: width, height: height)
            : CGSize(width: height, height: width)

        // 缩到带里放得下（还要顾上转完之后的朝向）。
        let limit = band.insetBy(dx: band.width * 0.06, dy: band.height * 0.06)
        let shrink = shrinkFactor(
            width: footprint.width, height: footprint.height, into: limit)
        let drawnWidth = width * shrink
        let drawnHeight = height * shrink
        footprint = rotation == 0
            ? CGSize(width: drawnWidth, height: drawnHeight)
            : CGSize(width: drawnHeight, height: drawnWidth)

        var center = resolved.point
        switch resolved.align {
        case .start: center.x = resolved.point.x + footprint.width / 2
        case .center: break
        case .end: center.x = resolved.point.x - footprint.width / 2
        }
        let edge = max(2, 0.015 * reference * scale)
        center.y = clamp(
            center.y,
            low: footprint.height / 2 + edge,
            high: canvas.height - footprint.height / 2 - edge)
        center.x = clamp(
            center.x,
            low: footprint.width / 2,
            high: canvas.width - footprint.width / 2)

        return (
            CGRect(
                x: center.x - drawnWidth / 2, y: center.y - drawnHeight / 2,
                width: drawnWidth, height: drawnHeight),
            rotation)
    }

    private static func clamp(_ value: CGFloat, low: CGFloat, high: CGFloat) -> CGFloat {
        guard high >= low else { return (low + high) / 2 }
        return min(max(value, low), high)
    }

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
