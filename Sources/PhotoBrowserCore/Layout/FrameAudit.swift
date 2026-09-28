import Foundation
import CoreGraphics
import CoreText

/// 相框合成的体检。
///
/// 模板是手写的坐标，22 个模板 × 各种照片比例 × 各个品牌，人眼盯不过来。
/// 这里把「有没有画出格」「有没有该出现的标志没出现」变成可断言的问题，
/// 单测和 CLI 自检都跑它。
public enum FrameAudit {

    public struct Issue: Equatable, CustomStringConvertible {
        public enum Kind: Equatable {
            /// 元素（文字 / 标志）有一部分跑到画布外面了。
            case outOfCanvas
            /// 两条文字压在一起了。
            case overlappingText
            /// 贴纸压在文字或标志上了。
            case overlappingSticker
            /// 模板点名要标志，但这个品牌的 EXIF 匹配不上。
            case missingLogo
            /// 模板要标志，品牌也匹配上了，却一个都没画出来。
            case emptyLogo
            /// 照片跑到画布外面了（留白算错）。
            case photoOutOfCanvas
        }

        public let kind: Kind
        public let detail: String

        public init(kind: Kind, detail: String) {
            self.kind = kind
            self.detail = detail
        }

        public var description: String { "\(kind) \(detail)" }
    }

    /// 元素超出画布多少像素之内不算问题。四舍五入和字形侧边距都会带来一两个像素的误差。
    public static let tolerance: CGFloat = 1.5

    public static func issues(
        template: FrameTemplate,
        composition: FrameComposition
    ) -> [Issue] {
        var issues: [Issue] = []
        let canvas = CGRect(origin: .zero, size: composition.canvasSize)

        // 模板里点名了标志吗？
        let wantedLogos = template.elements.contains { if case .logo = $0 { return true } else { return false } }
        if wantedLogos, composition.logos.isEmpty {
            issues.append(Issue(
                kind: .emptyLogo,
                detail: "模板要标志，但没画出来（EXIF 厂商没匹配上，或缺少对应形态）"))
        }

        // 照片该在画布内。
        if !fits(composition.photoRect, in: canvas) {
            issues.append(Issue(
                kind: .photoOutOfCanvas,
                detail: "照片 \(describe(composition.photoRect)) 超出画布 \(describe(canvas))"))
        }

        for logo in composition.logos {
            let box = logo.visualRect
            if !fits(box, in: canvas) {
                issues.append(Issue(
                    kind: .outOfCanvas,
                    detail: "标志 \(logo.asset) \(describe(box)) 出格"))
            }
        }

        for sticker in composition.stickers {
            let box = sticker.visualRect
            if !fits(box, in: canvas) {
                issues.append(Issue(
                    kind: .outOfCanvas,
                    detail: "贴纸 \(sticker.id) \(describe(box)) 出格"))
            }
        }

        var boxes: [(String, CGRect)] = []
        for text in composition.texts {
            guard let rect = inkBounds(text) else { continue }
            boxes.append((text.string, rect))
            // 图内叠加那一族没有留白，文字压在照片上，同样以画布为界。
            if !fits(rect, in: canvas) {
                issues.append(Issue(
                    kind: .outOfCanvas,
                    detail: "文字「\(text.string)」\(describe(rect)) 出格"))
            }
        }

        for (index, first) in boxes.enumerated() {
            for second in boxes[(index + 1)...] {
                let overlap = first.1.intersection(second.1)
                if overlap.isNull { continue }
                let area = overlap.width * overlap.height
                if area > 4 {
                    issues.append(Issue(
                        kind: .overlappingText,
                        detail: "「\(first.0)」和「\(second.0)」压在一起 \(describe(overlap))"))
                }
            }
        }

        // 手写贴纸压在别的东西上是很难看出来的 —— 贴在照片上时它本来就是「压上去」的，
        // 但压住机型那行、或者和品牌标志叠在一起，就是摆错了。
        let obstacles = boxes.map(\.1) + composition.logos.map(\.visualRect)
        for sticker in composition.stickers {
            let box = sticker.visualRect
            for obstacle in obstacles {
                let overlap = box.intersection(obstacle)
                guard !overlap.isNull, overlap.width * overlap.height > 4 else { continue }
                issues.append(Issue(
                    kind: .overlappingSticker,
                    detail: "贴纸 \(sticker.id) 压在别的东西上 \(describe(overlap))"))
            }
        }

        return issues
    }

    /// 直接从计划体检。计划里已经有全部摆放结果，调用方不必自己攒一份 composition。
    public static func issues(template: FrameTemplate, plan: LayoutPlan) -> [Issue] {
        let photoRect = plan.layers.compactMap { layer -> CGRect? in
            if case let .photo(_, rect, _) = layer { return rect }
            return nil
        }.first ?? CGRect(origin: .zero, size: plan.canvasSize)
        return issues(
            template: template,
            composition: FrameComposition(
                canvasSize: plan.canvasSize,
                background: plan.colors["bg_color"] ?? .white,
                photoRect: photoRect,
                texts: plan.frameTexts,
                logos: plan.frameLogos,
                stickers: plan.frameStickers,
                scrim: plan.frameScrim))
    }

    /// 一行文字的墨迹范围（画布像素，含旋转）。
    static func inkBounds(_ text: FrameTextPlacement) -> CGRect? {
        guard !text.string.isEmpty, text.pointSize > 0 else { return nil }
        let font = LayoutRenderer.frameFont(role: text.role, size: text.pointSize, weight: text.weight)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        if text.tracking != 0 { attributes[kCTKernAttributeName] = text.tracking }
        guard let attributed = CFAttributedStringCreate(
                nil, text.string as CFString, attributes as CFDictionary) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard width > 0 else { return nil }

        // 和 LayoutRenderer.drawFrameText 用同一套偏移：align 决定横向，行高决定纵向。
        let offsetX: CGFloat
        switch text.align {
        case .start: offsetX = 0
        case .center: offsetX = -width / 2
        case .end: offsetX = -width
        }
        // 渲染时文字被翻回正向，纵向覆盖 [anchor - ascent, anchor + descent]。
        let local = CGRect(
            x: offsetX,
            y: -(ascent - descent) / 2 - ascent,
            width: width,
            height: ascent + descent)
        let placed = local.offsetBy(dx: text.anchorPoint.x, dy: text.anchorPoint.y)
        guard text.rotation != 0 else { return placed }

        // 绕锚点旋转，取轴对齐外框。
        let angle = text.rotation * .pi / 180
        let corners = [
            CGPoint(x: placed.minX, y: placed.minY),
            CGPoint(x: placed.maxX, y: placed.minY),
            CGPoint(x: placed.maxX, y: placed.maxY),
            CGPoint(x: placed.minX, y: placed.maxY)
        ].map { point -> CGPoint in
            let dx = point.x - text.anchorPoint.x
            let dy = point.y - text.anchorPoint.y
            return CGPoint(
                x: text.anchorPoint.x + dx * cos(angle) - dy * sin(angle),
                y: text.anchorPoint.y + dx * sin(angle) + dy * cos(angle))
        }
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        return CGRect(
            x: xs.min() ?? 0, y: ys.min() ?? 0,
            width: (xs.max() ?? 0) - (xs.min() ?? 0),
            height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    private static func fits(_ rect: CGRect, in canvas: CGRect) -> Bool {
        canvas.insetBy(dx: -tolerance, dy: -tolerance).contains(rect)
    }

    static func describe(_ rect: CGRect) -> String {
        String(
            format: "(%.0f,%.0f %.0f×%.0f)",
            rect.minX, rect.minY, rect.width, rect.height)
    }
}
