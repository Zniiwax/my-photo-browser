import Foundation
import CoreGraphics

extension FrameTemplate {

    /// 内置模板。第一版只做「信息条」家族 —— 先把模板结构和 EXIF 渲染跑通，
    /// 其余家族（留白 / 图内叠加 / 竖排）按同一套结构补即可。
    ///
    /// 关于 logo：AfterFrame 那里放的是相机品牌的矢量标志。品牌标志属于各自
    /// 的权利人，这一版先用**品牌字标**（大写 + 加字距的文字）占住同一位置，
    /// 效果接近而且没有授权问题。要换成真正的标志，只要给这个位置加一种
    /// 「图片元素」即可（`NSImage` 在 macOS 上能直接读 SVG）。
    public static let builtIn: [FrameTemplate] = [
        .barID, .barDark, .barExif, .barFull
    ]

    public static func template(id: String) -> FrameTemplate? {
        builtIn.first { $0.id == id }
    }

    // MARK: - 信息条 · 机型

    /// 左边机型 + 镜头两行，右边品牌字标。
    public static let barID = FrameTemplate(
        id: "bar-id",
        name: "信息条 · 机型",
        padding: FramePadding(bottom: 0.122),
        background: LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        elements: [
            .text(FrameTextElement(
                content: "{camera_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.024, color: .frameInk, group: "info")),
            .text(FrameTextElement(
                content: "{lens_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.0165, color: .frameSub, group: "info")),
            .text(FrameTextElement(
                content: "{camera_brand}",
                anchor: FrameAnchor(region: .bottom, align: .end, position: .center, inset: 0.05),
                size: 0.019, color: .frameInk, tracking: 0.10, uppercased: true))
        ])

    // MARK: - 信息条 · 黑

    /// 同上，深底浅字。
    public static let barDark = FrameTemplate(
        id: "bar-dark",
        name: "信息条 · 黑",
        padding: FramePadding(bottom: 0.122),
        background: LayoutColor(red: 0x0C, green: 0x0C, blue: 0x0C),
        elements: [
            .text(FrameTextElement(
                content: "{camera_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.024, color: .frameLight, group: "info")),
            .text(FrameTextElement(
                content: "{lens_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.0165, color: .frameDim, group: "info")),
            .text(FrameTextElement(
                content: "{camera_brand}",
                anchor: FrameAnchor(region: .bottom, align: .end, position: .center, inset: 0.05),
                size: 0.019, color: .frameLight, tracking: 0.10, uppercased: true))
        ])

    // MARK: - 信息条 · 参数

    /// 左边品牌字标，右边带标签的曝光参数。
    public static let barExif = FrameTemplate(
        id: "bar-exif",
        name: "信息条 · 参数",
        padding: FramePadding(bottom: 0.118),
        background: LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        elements: [
            .text(FrameTextElement(
                content: "{camera_brand}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.019, color: .frameInk, tracking: 0.10, uppercased: true)),
            .text(FrameTextElement(
                fields: [.aperture, .shutter, .iso],
                labeled: true,
                anchor: FrameAnchor(region: .bottom, align: .end, position: .center, inset: 0.05),
                size: 0.0165,
                color: LayoutColor(red: 0x4A, green: 0x4A, blue: 0x4A)))
        ])

    // MARK: - 信息条 · 全信息

    /// 左边机型 + 镜头，右边上半品牌字标、下半完整曝光参数。
    public static let barFull = FrameTemplate(
        id: "bar-full",
        name: "信息条 · 全信息",
        padding: FramePadding(bottom: 0.138),
        background: LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF),
        elements: [
            .text(FrameTextElement(
                content: "{camera_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.022, color: .frameInk, group: "info")),
            .text(FrameTextElement(
                content: "{lens_model}",
                anchor: FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.05),
                size: 0.0155, color: .frameSub, group: "info")),
            .text(FrameTextElement(
                content: "{camera_brand}",
                anchor: FrameAnchor(region: .bottom, align: .end, position: .start, inset: 0.05),
                size: 0.018, color: .frameInk, tracking: 0.10, uppercased: true)),
            .text(FrameTextElement(
                fields: [.focal, .aperture, .shutter, .iso],
                anchor: FrameAnchor(region: .bottom, align: .end, position: .end, inset: 0.05),
                size: 0.0145,
                color: LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A)))
        ])
}
