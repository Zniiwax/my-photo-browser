import Foundation
import CoreGraphics

// 模板里的颜色（和参考实现一致）
private let ink = LayoutColor.frameInk          // 主文字
private let sub = LayoutColor.frameSub          // 次要文字
private let light = LayoutColor.frameLight      // 深底上的主文字
private let dim = LayoutColor.frameDim          // 深底上的次要文字
private let white = LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF)
private let paper = LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF)
private let black = LayoutColor(red: 0x0C, green: 0x0C, blue: 0x0C)

/// 曝光参数行的统一写法。
private func exif(
    _ fields: [FrameExifField],
    labeled: Bool = false,
    color: LayoutColor,
    size: CGFloat,
    anchor: FrameAnchor,
    tracking: CGFloat = 0,
    rotation: CGFloat = 0,
    opacity: CGFloat = 1,
    soloAnchor: FrameAnchorOverride? = nil
) -> FrameElement {
    .text(FrameTextElement(
        fields: fields, labeled: labeled, anchor: anchor,
        size: size, color: color, tracking: tracking, rotation: rotation,
        opacity: opacity, soloAnchor: soloAnchor))
}

private func text(
    _ content: String,
    color: LayoutColor,
    size: CGFloat,
    anchor: FrameAnchor,
    group: String? = nil,
    weight: FrameWeight = .regular,
    tracking: CGFloat = 0,
    rotation: CGFloat = 0,
    opacity: CGFloat = 1,
    soloAnchor: FrameAnchorOverride? = nil
) -> FrameElement {
    .text(FrameTextElement(
        content: content, anchor: anchor, size: size, weight: weight,
        color: color, tracking: tracking, rotation: rotation,
        group: group, opacity: opacity, soloAnchor: soloAnchor))
}

private func logo(
    _ variant: String,
    anchor: FrameAnchor,
    size: CGFloat,
    color: LayoutColor? = nil,
    strict: Bool = false,
    opacity: CGFloat = 1,
    soloAnchor: FrameAnchorOverride? = nil
) -> FrameElement {
    .logo(FrameLogoElement(
        variantID: variant,
        kind: FrameLogoKind(rawValue: variant) ?? .symbol,
        anchor: anchor, size: size, color: color,
        strict: strict, opacity: opacity, soloAnchor: soloAnchor))
}

extension FrameTemplate {

    /// 内置模板，22 个、6 个家族。
    ///
    /// 单位都是「参考长度」的比例（照片短边 × 1.5），所以同一个模板在任何像素尺寸上
    /// 比例一致。品牌标志从 EXIF 的厂商字段匹配，一个模板适配所有品牌。
    public static let builtIn: [FrameTemplate] = [
        // ── 信息条 Bar ──
        FrameTemplate(
            id: "bar-id", name: "信息条 · 机型", family: .bar,
            padding: FramePadding(bottom: 0.122), background: paper,
            elements: [
                text("{camera_model}", color: ink, size: 0.024, anchor: .bottom(), group: "info"),
                text("{lens_model}", color: sub, size: 0.0165, anchor: .bottom(), group: "info"),
                logo("symbol", anchor: .bottom(.end), size: 0.062)
            ]),
        FrameTemplate(
            id: "bar-dark", name: "信息条 · 黑", family: .bar,
            padding: FramePadding(bottom: 0.122), background: black,
            elements: [
                text("{camera_model}", color: light, size: 0.024, anchor: .bottom(), group: "info"),
                text("{lens_model}", color: dim, size: 0.0165, anchor: .bottom(), group: "info"),
                logo("symbol", anchor: .bottom(.end), size: 0.062, color: light)
            ]),
        FrameTemplate(
            id: "bar-exif", name: "信息条 · 参数", family: .bar,
            padding: FramePadding(bottom: 0.118), background: paper,
            elements: [
                logo("symbol", anchor: .bottom(.start), size: 0.055),
                exif([.aperture, .shutter, .iso], labeled: true,
                     color: LayoutColor(red: 0x4A, green: 0x4A, blue: 0x4A),
                     size: 0.0165, anchor: .bottom(.end))
            ]),
        FrameTemplate(
            id: "bar-full", name: "信息条 · 全信息", family: .bar,
            padding: FramePadding(bottom: 0.138), background: paper,
            elements: [
                text("{camera_model}", color: ink, size: 0.022, anchor: .bottom(), group: "info"),
                text("{lens_model}", color: sub, size: 0.0155, anchor: .bottom(), group: "info"),
                logo("symbol", anchor: .bottom(.end, .start), size: 0.05),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A),
                     size: 0.0145, anchor: .bottom(.end, .end))
            ]),

        // ── 留白 Margin ──
        FrameTemplate(
            id: "margin-logo", name: "留白 · 标志居中", family: .margin,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.15, left: 0.05),
            background: paper,
            elements: [
                logo("wordmark", anchor: .bottom(.center, .center, inset: 0.05, dy: -0.012), size: 0.085),
                exif([.aperture, .shutter, .iso], labeled: true,
                     color: LayoutColor(red: 0x6E, green: 0x6E, blue: 0x6E),
                     size: 0.0155, anchor: .bottom(.center, .center, inset: 0.05, dy: 0.04))
            ]),
        FrameTemplate(
            id: "margin-gold", name: "留白 · 金标", family: .margin,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.14, left: 0.05),
            background: LayoutColor(red: 0xFB, green: 0xFA, blue: 0xF7),
            elements: [
                logo("wordmark", anchor: .bottom(.center), size: 0.085,
                     color: LayoutColor(red: 0xB0, green: 0x8D, blue: 0x4C))
            ]),
        FrameTemplate(
            id: "border-stack", name: "白边 · 居中", family: .margin,
            padding: FramePadding(top: 0.045, right: 0.045, bottom: 0.2, left: 0.045),
            background: paper,
            elements: [
                logo("symbol", anchor: .bottom(.center, .center, inset: 0.05, dy: -0.052), size: 0.06),
                text("{camera_model}", color: ink, size: 0.022,
                     anchor: .bottom(.center, .center, inset: 0.05, dy: 0.032), group: "info"),
                text("{lens_model}", color: LayoutColor(red: 0xA0, green: 0xA0, blue: 0xA0),
                     size: 0.016,
                     anchor: .bottom(.center, .center, inset: 0.05, dy: 0.032), group: "info")
            ]),
        FrameTemplate(
            id: "gallery-split", name: "画廊 · 两端对齐", family: .margin,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.12, left: 0.05),
            background: paper,
            elements: [
                text("{camera_model}", color: ink, size: 0.02,
                     anchor: .bottom(.start, .center, inset: 0.055), group: "info"),
                text("{lens_model}", color: sub, size: 0.0145,
                     anchor: .bottom(.start, .center, inset: 0.055), group: "info"),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A),
                     size: 0.0145, anchor: .bottom(.end, .center, inset: 0.055))
            ]),
        FrameTemplate(
            id: "margin-tb", name: "留白 · 上下分置", family: .margin,
            padding: FramePadding(top: 0.1, right: 0.05, bottom: 0.1, left: 0.05),
            background: paper,
            elements: [
                logo("wordmark", anchor: .top(), size: 0.07),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x6E, green: 0x6E, blue: 0x6E),
                     size: 0.015, anchor: .bottom(.center), tracking: 0.06)
            ]),
        FrameTemplate(
            id: "text-margin", name: "留白 · 仅机型", family: .margin,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.12, left: 0.05),
            background: paper,
            elements: [
                text("{camera_model}", color: ink, size: 0.022,
                     anchor: .bottom(.center, .center, inset: 0.05, dy: -0.01)),
                exif([.focal, .aperture, .shutter, .iso], color: sub,
                     size: 0.0135,
                     anchor: .bottom(.center, .center, inset: 0.05, dy: 0.032),
                     tracking: 0.05)
            ]),

        // ── 杂志封面 Editorial ──
        FrameTemplate(
            id: "mag-cover", name: "杂志封面", family: .editorial,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.145, left: 0.05),
            background: paper,
            elements: [
                text("{camera_model}", color: ink, size: 0.034,
                     anchor: .bottom(.start, .center, inset: 0.055, dy: -0.012),
                     weight: .light),
                exif([.focal, .aperture, .shutter, .iso], color: sub, size: 0.0125,
                     anchor: .bottom(.start, .center, inset: 0.055, dy: 0.034),
                     tracking: 0.04),
                logo("symbol", anchor: .bottom(.end, .center, inset: 0.055), size: 0.072)
            ]),

        // ── 图内叠加 Overlay（照片上压一层渐隐，白字才读得出来）──
        FrameTemplate(
            id: "overlay-exif", name: "图内叠加 · 居中", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(toOpacity: 0.5, height: 0.32),
            elements: [
                logo("symbol", anchor: .over(.center, .at(0.86)), size: 0.05,
                     color: white, opacity: 0.95),
                exif([.aperture, .shutter, .iso], labeled: true, color: white,
                     size: 0.016, anchor: .over(.center, .at(0.94)),
                     tracking: 0.02, opacity: 0.92)
            ]),
        FrameTemplate(
            id: "overlay-stack", name: "图内叠加 · 左下", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(toOpacity: 0.55, height: 0.42),
            elements: [
                logo("symbol", anchor: .over(.start, .at(0.78), inset: 0.055), size: 0.06,
                     color: white, opacity: 0.95),
                text("{camera_model}", color: white, size: 0.022,
                     anchor: .over(.start, .at(0.89), inset: 0.055)),
                exif([.focal, .aperture, .shutter, .iso], color: white, size: 0.014,
                     anchor: .over(.start, .at(0.95), inset: 0.055), opacity: 0.85)
            ]),
        FrameTemplate(
            id: "overlay-corners", name: "图内叠加 · 四角", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(toOpacity: 0.45, height: 0.4),
            elements: [
                text("{date}", color: white, size: 0.014,
                     anchor: .over(.start, .at(0.07), inset: 0.05), opacity: 0.92),
                logo("symbol", anchor: .over(.end, .at(0.075), inset: 0.05), size: 0.045,
                     color: white, opacity: 0.95),
                text("{camera_model}", color: white, size: 0.02,
                     anchor: .over(.start, .at(0.93), inset: 0.05)),
                exif([.aperture, .shutter, .iso], color: white, size: 0.014,
                     anchor: .over(.end, .at(0.93), inset: 0.05), opacity: 0.85)
            ]),
        FrameTemplate(
            id: "overlay-top", name: "图内叠加 · 顶标", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(edge: .top, toOpacity: 0.45, height: 0.3),
            elements: [
                logo("wordmark", anchor: .over(.center, .at(0.08)), size: 0.05,
                     color: white, opacity: 0.95)
            ]),
        FrameTemplate(
            id: "overlay-min", name: "图内叠加 · 仅参数", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(toOpacity: 0.5, height: 0.28),
            elements: [
                exif([.aperture, .shutter, .iso], labeled: true, color: white,
                     size: 0.016, anchor: .over(.center, .at(0.93)),
                     tracking: 0.02, opacity: 0.92)
            ]),
        FrameTemplate(
            id: "corner-logo", name: "图内叠加 · 角标", family: .overlay,
            padding: FramePadding(), background: .black,
            scrim: FrameScrim(toOpacity: 0.4, height: 0.24),
            elements: [
                logo("symbol", anchor: .over(.end, .at(0.9), inset: 0.05), size: 0.07,
                     color: white, opacity: 0.96)
            ]),

        // ── 双标 Dual（品牌没有第二个标志时，剩下的那个自动居中）──
        FrameTemplate(
            id: "dual-stack", name: "双标 · 居中", family: .dual,
            padding: FramePadding(top: 0.05, right: 0.05, bottom: 0.16, left: 0.05),
            background: paper,
            elements: [
                logo("symbol", anchor: .bottom(.center, .center, inset: 0.05, dy: -0.03),
                     size: 0.062, strict: true, soloAnchor: FrameAnchorOverride(dy: 0)),
                logo("wordmark", anchor: .bottom(.center, .center, inset: 0.05, dy: 0.04),
                     size: 0.06, strict: true, soloAnchor: FrameAnchorOverride(dy: 0))
            ]),
        FrameTemplate(
            id: "dual-bar", name: "双标 · 信息条", family: .dual,
            padding: FramePadding(bottom: 0.122), background: paper,
            elements: [
                logo("wordmark", anchor: .bottom(.start), size: 0.05, strict: true),
                logo("symbol", anchor: .bottom(.end, .start), size: 0.05, strict: true,
                     soloAnchor: FrameAnchorOverride(align: .start, position: .center)),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A),
                     size: 0.0145, anchor: .bottom(.end, .end),
                     soloAnchor: FrameAnchorOverride(position: .center))
            ]),

        // ── 竖排 Vertical（照片旁边一条纯色窄条，放标志和竖排参数）──
        FrameTemplate(
            id: "vbar-right", name: "竖排 · 右侧条", family: .vertical,
            padding: FramePadding(right: 0.12), background: paper,
            elements: [
                logo("symbol", anchor: .side(.right, at: 0.1), size: 0.05),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A),
                     size: 0.013, anchor: .side(.right, at: 0.58),
                     tracking: 0.08, rotation: 90)
            ]),
        FrameTemplate(
            id: "vbar-left", name: "竖排 · 左侧条", family: .vertical,
            padding: FramePadding(left: 0.11), background: paper,
            elements: [
                logo("symbol", anchor: .side(.left, at: 0.1), size: 0.05),
                text("{camera_model}", color: ink, size: 0.016,
                     anchor: .side(.left, at: 0.6), rotation: 90)
            ]),
        FrameTemplate(
            id: "corner-vert", name: "大留白 · 角标竖参数", family: .vertical,
            padding: FramePadding(top: 0.07, right: 0.1, bottom: 0.06, left: 0.06),
            background: paper,
            elements: [
                logo("symbol", anchor: .top(.start), size: 0.05),
                exif([.focal, .aperture, .shutter, .iso],
                     color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A),
                     size: 0.0125, anchor: .side(.right, at: 0.5),
                     tracking: 0.06, rotation: 90)
            ])
    ]

    public static func template(id: String) -> FrameTemplate? {
        builtIn.first { $0.id == id }
    }

    /// 按家族分组，界面用。
    public static func grouped() -> [(family: FrameFamily, templates: [FrameTemplate])] {
        FrameFamily.allCases.compactMap { family in
            let templates = builtIn.filter { $0.family == family }
            return templates.isEmpty ? nil : (family, templates)
        }
    }
}
