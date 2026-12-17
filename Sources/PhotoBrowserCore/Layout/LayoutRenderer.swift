import Foundation
import CoreGraphics
import ImageIO
import CoreText

/// 读排版用的源图。
public enum LayoutImageLoader {

    /// 长边上限。2×/3×/4× 成品和原图尺寸拼图都需要比 1080 大得多的源图，
    /// 上限太低会让「放大画布」变成「放大一张已经缩小过的小图」，看起来就是糊。
    public static let defaultMaxPixelSize = 6144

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

    /// - Parameter stickers: 贴纸素材表（plan 里的 `frameStickers` 按 id 在这里取图）。
    ///   和照片一样，plan 只带位置，像素由调用方递进来 —— 所以规划层依旧可以纯几何单测。
    public static func render(
        plan: LayoutPlan,
        sources: [CGImage],
        stickers: [String: CGImage] = [:]
    ) -> CGImage? {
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
                if plan.kind == .stitch
                    || plan.kind == .mixedPack
                    || (plan.kind == .scatterCollage
                        && plan.tileIndex(forRect: rect) != nil) {
                    // 长图拼接、横竖混拼和小图：整张都要露出来，不能裁。
                    drawContain(image, in: rect, context: context)
                } else {
                    drawCover(image, in: rect, focus: focus, context: context)
                }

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

        // 相框：压暗层在照片上，标志和文字再压上去。
        if let scrim = plan.frameScrim {
            drawScrim(scrim, canvas: plan.canvasSize, context: context)
        }
        for logo in plan.frameLogos {
            drawFrameLogo(logo, context: context, shadow: plan.frameScrim != nil)
        }
        for sticker in plan.frameStickers {
            guard let image = stickers[sticker.id] else { continue }
            drawImage(
                image, rect: sticker.rect, tint: sticker.tint,
                opacity: sticker.opacity, rotation: sticker.rotation,
                shadow: plan.frameScrim != nil, context: context)
        }
        for text in plan.frameTexts {
            let (placed, shadow) = overlayAdjusted(text, plan: plan, context: context)
            drawFrameText(placed, context: context, shadow: shadow)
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

    /// 等比完整放进 `rect`。散落拼贴的照片卡已经按源图比例生成，
    /// 这里再走 contain 是为了把「不变形、不裁切」保证在最终绘制层。
    static func drawContain(_ image: CGImage, in rect: CGRect, context: CGContext) {
        let sourceWidth = CGFloat(image.width)
        let sourceHeight = CGFloat(image.height)
        guard sourceWidth > 0, sourceHeight > 0, rect.width > 0, rect.height > 0 else {
            return
        }
        let scale = min(rect.width / sourceWidth, rect.height / sourceHeight)
        let drawRect = CGRect(
            x: rect.midX - sourceWidth * scale / 2,
            y: rect.midY - sourceHeight * scale / 2,
            width: sourceWidth * scale,
            height: sourceHeight * scale)
        context.saveGState()
        context.clip(to: rect)
        context.interpolationQuality = .high
        BlockColorSampler.drawUpright(image, in: drawRect, context: context)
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

    /// 压在图上的文字，颜色由它背后的亮度决定。
    ///
    /// 白字压在亮天空上就没了 —— 这一族模板的底色是照片本身，写死颜色必然有一半场合不可读。
    /// 所以取锚点附近一块的平均亮度：暗底用白字，亮底用深字，再补一层反色的柔影。
    /// 这一条和参考实现一致。
    static func overlayAdjusted(
        _ text: FrameTextPlacement,
        plan: LayoutPlan,
        context: CGContext
    ) -> (FrameTextPlacement, CGColor?) {
        guard plan.frameScrim != nil else { return (text, nil) }

        let box = CGRect(
            x: text.anchorPoint.x - plan.canvasSize.width * 0.34 / 2,
            y: text.anchorPoint.y - text.pointSize * 1.6 / 2,
            width: plan.canvasSize.width * 0.34,
            height: text.pointSize * 1.6)
        let luminance = sampleLuminance(in: box, context: context, canvas: plan.canvasSize)
        let onDark = luminance < 0.55

        var placed = text
        placed.color = onDark ? .frameLight : .frameInk
        let shadow = (onDark ? LayoutColor.black : LayoutColor.white)
            .cgColor(alpha: 0.38)
        return (placed, shadow)
    }

    /// 一块区域的平均亮度（0–1）。取不到像素时返回 0.3，和参考实现的兜底一致。
    ///
    /// 位图上下文的内存是「第一行即图像顶部」，和画布坐标（左上原点）同向，
    /// 所以直接用画布坐标算下标即可，不用管绘制时的翻转变换。
    static func sampleLuminance(in rect: CGRect, context: CGContext, canvas: CGSize) -> CGFloat {
        guard let data = context.data,
              let bytesPerRow = Optional(context.bytesPerRow),
              bytesPerRow > 0 else { return 0.3 }

        let width = Int(canvas.width)
        let height = Int(canvas.height)
        let x0 = max(0, Int(rect.minX.rounded()))
        let y0 = max(0, Int(rect.minY.rounded()))
        let x1 = min(width, max(x0 + 1, Int(rect.maxX.rounded())))
        let y1 = min(height, max(y0 + 1, Int(rect.maxY.rounded())))
        guard x1 > x0, y1 > y0 else { return 0.3 }

        let buffer = data.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0
        var count = 0
        // 每 4 个像素采一个，和参考实现一致。
        for y in stride(from: y0, to: y1, by: 2) {
            let row = y * bytesPerRow
            for x in stride(from: x0, to: x1, by: 2) {
                let offset = row + x * 4
                sum += 0.299 * Double(buffer[offset])
                    + 0.587 * Double(buffer[offset + 1])
                    + 0.114 * Double(buffer[offset + 2])
                count += 1
            }
        }
        guard count > 0 else { return 0.3 }
        return CGFloat(sum / Double(count) / 255)
    }

    /// 照片上的渐隐压暗层。「图内叠加」那一族用它保证白字在亮照片上也能读。
    static func drawScrim(_ scrim: FrameScrim, canvas: CGSize, context: CGContext) {
        let height = min(canvas.height, scrim.height * canvas.height)
        guard height >= 1, canvas.width >= 1 else { return }

        let rect: CGRect
        switch scrim.edge {
        case .bottom:
            rect = CGRect(x: 0, y: canvas.height - height, width: canvas.width, height: height)
        case .top:
            rect = CGRect(x: 0, y: 0, width: canvas.width, height: height)
        }

        let from = scrim.color.cgColor(alpha: scrim.fromOpacity)
        let to = scrim.color.cgColor(alpha: scrim.toOpacity)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(
                colorsSpace: space, colors: [from, to] as CFArray, locations: [0, 1])
        else { return }

        // 起点贴着照片那头（透明），终点贴着画布边缘（压暗）。
        let start: CGPoint
        let end: CGPoint
        switch scrim.edge {
        case .bottom:
            start = CGPoint(x: rect.midX, y: rect.minY)
            end = CGPoint(x: rect.midX, y: rect.maxY)
        case .top:
            start = CGPoint(x: rect.midX, y: rect.maxY)
            end = CGPoint(x: rect.midX, y: rect.minY)
        }

        context.saveGState()
        context.clip(to: rect)
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
        context.restoreGState()
    }

    /// 标志图片缓存。同一个资源只读一次；用 NSCache 限制数量，
    /// 免得宽字标（几千像素宽）把内存占满。
    private static let logoCache: NSCache<NSString, CGImageBox> = {
        let cache = NSCache<NSString, CGImageBox>()
        cache.countLimit = 8
        return cache
    }()

    static func logoImage(asset: String) -> CGImage? {
        if let cached = logoCache.object(forKey: asset as NSString) { return cached.image }

        let directory = "Logos/" + (asset as NSString).deletingLastPathComponent
        let name = (asset as NSString).lastPathComponent
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: directory),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        logoCache.setObject(CGImageBox(image), forKey: asset as NSString)
        return image
    }

    /// 画一枚品牌标志。
    ///
    /// 单色标志在透明度层里用 `sourceIn` 填色 —— 这样一份资源能出黑 / 白 / 品牌色
    /// 任意一种；锁色的标志（徕卡红点）直接画，保留原色。
    /// `shadow` 给压在照片上的标志补一层柔影：浅色标志压在亮背景上，没有影子就看不见了。
    static func drawFrameLogo(
        _ logo: FrameLogoPlacement,
        context: CGContext,
        shadow: Bool = false
    ) {
        guard let image = logoImage(asset: logo.asset),
              logo.rect.width >= 1, logo.rect.height >= 1 else { return }
        drawImage(
            image, rect: logo.rect, tint: logo.tint,
            opacity: logo.opacity, rotation: logo.rotation,
            shadow: shadow, context: context)
    }

    /// 画一张图：绕框心旋转、按 alpha 染色、带柔影。标志和贴纸共用这一条路径 ——
    /// 两边的观感必须一致，不然换个素材类型就得重新调一遍参数。
    static func drawImage(
        _ image: CGImage,
        rect: CGRect,
        tint: LayoutColor?,
        opacity: CGFloat,
        rotation: CGFloat,
        shadow: Bool,
        context: CGContext
    ) {
        guard rect.width >= 1, rect.height >= 1 else { return }
        context.saveGState()
        // 绕框心旋转：竖条里的字标要顺着条子立起来。
        if rotation != 0 {
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: rotation * .pi / 180)
            context.translateBy(x: -rect.midX, y: -rect.midY)
        }
        if opacity < 1 { context.setAlpha(min(max(opacity, 0), 1)) }
        if shadow {
            context.setShadow(
                offset: .zero, blur: 10,
                color: LayoutColor.black.cgColor(alpha: 0.45))
        }
        if let tint {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            BlockColorSampler.drawUpright(image, in: rect, context: context)
            context.setBlendMode(.sourceIn)
            context.setFillColor(tint.cgColor)
            context.fill(rect)
            context.endTransparencyLayer()
        } else {
            BlockColorSampler.drawUpright(image, in: rect, context: context)
        }
        context.restoreGState()
    }

    /// 画一行相框文字。锚点是基准位置，`align` 决定文字相对锚点怎么放。
    static func drawFrameText(
        _ text: FrameTextPlacement,
        context: CGContext,
        shadow: CGColor? = nil
    ) {
        guard !text.string.isEmpty, text.pointSize > 0 else { return }

        let font = frameFont(role: text.role, size: text.pointSize, weight: text.weight)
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
        if text.opacity < 1 { context.setAlpha(min(max(text.opacity, 0), 1)) }
        if let shadow {
            context.setShadow(
                offset: .zero, blur: text.pointSize * 0.4, color: shadow)
        }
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
    ///
    /// `grotesk` 用的是随包分发的 **Outfit**（和 AfterFrame 同一款，OFL 许可），
    /// 逐字重的静态字面：Light / Regular / Medium / SemiBold / Bold。
    /// 拿不到字体文件时退回系统字体，不至于出不了图。
    static func frameFont(role: FrameFontRole, size: CGFloat, weight: FrameWeight) -> CTFont {
        switch role {
        case .grotesk:
            if let font = outfitFont(size: size, weight: weight) {
                return font
            }
            let type: CTFontUIFontType = weight.isBold ? .emphasizedSystem : .system
            return CTFontCreateUIFontForLanguage(type, size, nil)
                ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        case .serif:
            return CTFontCreateWithName((weight.isBold ? "Georgia-Bold" : "Georgia") as CFString, size, nil)
        case .mono:
            return CTFontCreateWithName((weight.isBold ? "Menlo-Bold" : "Menlo") as CFString, size, nil)
        case .hand:
            return CTFontCreateWithName("BradleyHandITCTT-Bold" as CFString, size, nil)
        }
    }

    /// 五个静态字面的文件名，PostScript 名和文件同名。
    static let outfitFaces: [FrameWeight: String] = [
        .light: "Outfit-Light",
        .regular: "Outfit-Regular",
        .medium: "Outfit-Medium",
        .semibold: "Outfit-SemiBold",
        .bold: "Outfit-Bold"
    ]

    /// 注册随包分发的字体，只做一次（static let 是惰性且线程安全的）。
    static let outfitRegistered: Bool = {
        var registered = false
        for face in outfitFaces.values {
            guard let url = Bundle.module.url(forResource: face, withExtension: "ttf") else { continue }
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) { registered = true }
        }
        return registered
    }()

    /// 取一个具体字重。拿不到就返回 nil，由调用方回退到系统字体。
    static func outfitFont(size: CGFloat, weight: FrameWeight) -> CTFont? {
        guard outfitRegistered, let face = outfitFaces[weight] else { return nil }
        let font = CTFontCreateWithName(face as CFString, size, nil)
        // 找不到时 CoreText 会静默回退到别的字体，这里确认一下确实是它。
        let name = CTFontCopyPostScriptName(font) as String
        return name == face ? font : nil
    }
}

extension FrameFontRole {
    /// 这个角色在这个环境里实际会用的字体（自检 / 诊断用）。
    ///
    /// 字体文件缺失时这里会露出回退结果 —— 相框「看着不太对」时第一个该看的就是它。
    public func resolvedFontName(weight: FrameWeight = .regular) -> String {
        let font = LayoutRenderer.frameFont(role: self, size: 12, weight: weight)
        return CTFontCopyPostScriptName(font) as String
    }

    /// 随包分发的相框字体有没有装上。
    public static var bundledFontsAvailable: Bool { LayoutRenderer.outfitRegistered }

    /// 量一行字的宽度。用来确认字重 / 字体真的生效了 ——
    /// 变量字体取不到轴时会静默退回默认实例，光看名字看不出来。
    public func measuredWidth(
        _ string: String,
        size: CGFloat = 100,
        weight: FrameWeight = .regular
    ) -> CGFloat {
        let font = LayoutRenderer.frameFont(role: self, size: size, weight: weight)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font]
        guard let attributed = CFAttributedStringCreate(
                nil, string as CFString, attributes as CFDictionary) else { return 0 }
        return CGFloat(CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(attributed), nil, nil, nil))
    }

    /// 这个角色实际生效的字体轴坐标。变量字体没吃到轴时这里是空的。
    public func resolvedVariation(weight: FrameWeight = .regular) -> [String: Double] {
        let font = LayoutRenderer.frameFont(role: self, size: 12, weight: weight)
        guard let axes = CTFontCopyVariation(font) as? [String: Any] else { return [:] }
        return axes.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }
}
