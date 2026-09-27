import Foundation
import CoreGraphics
import ImageIO
import CoreText

/// 读排版用的源图。
public enum LayoutImageLoader {

    /// 长边上限。排版成品最大也就 1920px，源图不需要按原分辨率全解出来。
    public static let defaultMaxPixelSize = 4096

    /// 读取一张照片，摆正 EXIF 方向并限制长边。
    ///
    /// 必须用 `FromImageAlways`：相机 / iPhone 拍的 JPEG 里内嵌的预览图可能只有
    /// 一百多像素，用 `FromImageIfAbsent` 会把它当成整张照片。
    public static func load(url: URL, maxPixelSize: Int = defaultMaxPixelSize) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return image
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// 把绘制计划画成一张图。
public enum LayoutRenderer {

    public static func render(plan: LayoutPlan, sources: [CGImage]) -> CGImage? {
        let width = plan.width
        let height = plan.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        // 先铺黑：画布上没有图层覆盖的地方不该是透明的。
        context.setFillColor(LayoutColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 翻成左上原点，和规划层的坐标一致（也跟 PIL 一致）。
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        for layer in plan.layers {
            switch layer {
            case .solid(let rect, let color):
                guard rect.width >= 1, rect.height >= 1 else { continue }
                context.setFillColor(color.cgColor)
                context.fill(rect)

            case .photo(let source, let rect, let focus):
                guard let image = resolve(source, in: sources) else { continue }
                drawCover(image, in: rect, focus: focus, context: context)

            case .dimmedPhoto(let source, let rect, let focus, let amount):
                guard let image = resolve(source, in: sources) else { continue }
                drawCover(image, in: rect, focus: focus, context: context)
                if amount > 0, rect.width >= 1, rect.height >= 1 {
                    // 等价于 Python 的 Image.blend(img, black, amount)。
                    context.setFillColor(CGColor(
                        srgbRed: 0, green: 0, blue: 0,
                        alpha: min(0.85, max(0, amount))))
                    context.fill(rect)
                }

            case .gradient(let rect, let top, let bottom):
                drawGradient(rect: rect, top: top, bottom: bottom, context: context)
            }
        }

        // 相框文字画在所有图层之上。
        for text in plan.frameTexts {
            drawFrameText(text, context: context)
        }

        return context.makeImage()
    }

    // MARK: - 内部

    /// 取源图；带 `crop` 时先裁出那一块（`CGImage.cropping` 不复制像素）。
    static func resolve(_ source: PhotoSource, in sources: [CGImage]) -> CGImage? {
        guard sources.indices.contains(source.index) else { return nil }
        let image = sources[source.index]
        guard let crop = source.crop else { return image }

        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clipped = crop.intersection(bounds).integral
        guard clipped.width >= 1, clipped.height >= 1 else { return nil }
        return image.cropping(to: clipped)
    }

    /// 等比放大到铺满 `rect`，再按 `focus` 取裁切位置（0.5 = 居中）。
    static func drawCover(_ image: CGImage, in rect: CGRect, focus: CGPoint, context: CGContext) {
        guard let placement = CoverCrop.placement(
            sourceSize: CGSize(width: image.width, height: image.height),
            in: rect,
            focus: focus) else { return }

        context.saveGState()
        context.clip(to: rect)
        context.interpolationQuality = .high
        BlockColorSampler.drawUpright(
            image,
            in: placement.drawRect,
            context: context)
        context.restoreGState()
    }

    /// 竖向渐变。在「y 向下」的空间里，起点在上端。
    static func drawGradient(rect: CGRect, top: LayoutColor, bottom: LayoutColor, context: CGContext) {
        guard rect.width >= 1, rect.height >= 1,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(
                colorsSpace: space,
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]) else { return }
        context.saveGState()
        context.clip(to: rect)
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.minY),
            end: CGPoint(x: rect.midX, y: rect.maxY),
            options: [])
        context.restoreGState()
    }

    // MARK: - 相框文字

    /// 画一行相框文字。锚点是基准位置，`align` 决定文字相对锚点怎么放。
    static func drawFrameText(_ text: FrameTextPlacement, context: CGContext) {
        guard !text.string.isEmpty, text.pointSize > 0 else { return }

        let font = frameFont(role: text.role, size: text.pointSize, bold: text.weight.isBold)
        // 用 CoreText 的属性键，不走 AppKit 的便利扩展 —— Core 层不依赖 UI 框架。
        var attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: text.color.cgColor
        ]
        if text.tracking != 0 { attributes[kCTKernAttributeName] = text.tracking }

        guard let attributed = CFAttributedStringCreate(
            nil, text.string as CFString, attributes as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attributed)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let offsetX: CGFloat
        switch text.align {
        case .start: offsetX = 0
        case .center: offsetX = -width / 2
        case .end: offsetX = -width
        }

        context.saveGState()
        context.translateBy(x: text.anchorPoint.x, y: text.anchorPoint.y)
        if text.rotation != 0 {
            context.rotate(by: text.rotation * .pi / 180)
        }
        // 上下文是「y 向下」的，文字矩阵要翻回来才正着。
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        // 纵向以行的视觉中心对齐锚点。
        context.textPosition = CGPoint(x: offsetX, y: (ascent - descent) / 2)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// 相框字体：模板写角色，这里映射到具体字体 —— 换字体不用改模板。
    static func frameFont(role: FrameFontRole, size: CGFloat, bold: Bool) -> CTFont {
        switch role {
        case .grotesk:
            let type: CTFontUIFontType = bold ? .emphasizedSystem : .system
            return CTFontCreateUIFontForLanguage(type, size, nil)
                ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        case .serif:
            return CTFontCreateWithName((bold ? "Georgia-Bold" : "Georgia") as CFString, size, nil)
        case .mono:
            return CTFontCreateWithName((bold ? "Menlo-Bold" : "Menlo") as CFString, size, nil)
        case .hand:
            return CTFontCreateWithName("BradleyHandITCTT-Bold" as CFString, size, nil)
        }
    }
}
