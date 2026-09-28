import Foundation
import CoreGraphics

/// 布局参考长度：照片短边 × 1.5。
///
/// 模板里的 `size`、`inset`、`dy` 都是它的比例 —— 所以同一个模板在 3000px 和
/// 6000px 的照片上比例完全一致，和 AfterFrame 的做法一致。
public let frameLayoutReferencePerShortEdge: CGFloat = 1.5

public func frameLayoutReference(photoWidth: Int, photoHeight: Int) -> CGFloat {
    CGFloat(min(photoWidth, photoHeight)) * frameLayoutReferencePerShortEdge
}

/// 四边留白，占参考长度的比例。
public struct FramePadding: Sendable, Equatable {
    public var top: CGFloat
    public var right: CGFloat
    public var bottom: CGFloat
    public var left: CGFloat

    public init(top: CGFloat = 0, right: CGFloat = 0, bottom: CGFloat = 0, left: CGFloat = 0) {
        self.top = top
        self.right = right
        self.bottom = bottom
        self.left = left
    }
}

/// 锚点：先选一条「带」，再决定带内的位置。
///
/// 这不是绝对坐标，所以「信息条底部左对齐」在横图、竖图、不同留白高度下都成立。
public struct FrameAnchor: Sendable, Equatable {
    /// 一条带：上留白 / 下留白 / 左留白 / 右留白 / 整张照片。
    public enum Region: String, Sendable, CaseIterable {
        case top, bottom, left, right, full
    }
    /// 横向位置。
    public enum Align: Sendable, Equatable {
        case start, center, end
    }
    /// 纵向位置。
    public enum Position: Sendable, Equatable {
        case start, center, end
        case at(CGFloat)
    }

    public var region: Region
    public var align: Align
    public var position: Position
    /// 与带边缘的距离，占参考长度的比例。
    public var inset: CGFloat
    public var dx: CGFloat
    public var dy: CGFloat

    public init(
        region: Region = .bottom,
        align: Align = .start,
        position: Position = .center,
        inset: CGFloat = 0.05,
        dx: CGFloat = 0,
        dy: CGFloat = 0
    ) {
        self.region = region
        self.align = align
        self.position = position
        self.inset = inset
        self.dx = dx
        self.dy = dy
    }
}

/// 字体角色。模板写角色，渲染时映射到具体字体 —— 换字体不用改模板。
public enum FrameFontRole: String, Sendable, CaseIterable, Identifiable {
    case grotesk
    case serif
    case mono
    case hand

    public var id: String { rawValue }
}

public enum FrameWeight: String, Sendable, CaseIterable {
    case light
    case regular
    case medium
    case semibold
    case bold

    public var isBold: Bool { self == .semibold || self == .bold }
}

extension FrameAnchor {
    /// 下留白那条带。
    public static func bottom(
        _ align: Align = .start,
        _ position: Position = .center,
        inset: CGFloat = 0.05,
        dy: CGFloat = 0
    ) -> FrameAnchor {
        FrameAnchor(region: .bottom, align: align, position: position, inset: inset, dy: dy)
    }

    /// 上留白那条带。
    public static func top(
        _ align: Align = .center,
        _ position: Position = .center,
        inset: CGFloat = 0.05,
        dy: CGFloat = 0
    ) -> FrameAnchor {
        FrameAnchor(region: .top, align: align, position: position, inset: inset, dy: dy)
    }

    /// 整张照片。「图内叠加」那一族用它。
    public static func over(
        _ align: Align = .center,
        _ position: Position = .center,
        inset: CGFloat = 0.05,
        dy: CGFloat = 0
    ) -> FrameAnchor {
        FrameAnchor(region: .full, align: align, position: position, inset: inset, dy: dy)
    }

    /// 侧边竖条。`at` 是纵向位置（0–1，铺满整张画布高度）。
    public static func side(
        _ region: Region,
        _ align: Align = .center,
        at position: CGFloat
    ) -> FrameAnchor {
        FrameAnchor(region: region, align: align, position: .at(position), inset: 0)
    }
}

/// 一行文字。
public struct FrameTextElement: Sendable, Equatable {
    /// 含 `{token}` 的文本；用 `fields` 时留空。
    public var content: String?
    /// 非空表示这是「曝光参数行」。
    public var fields: [FrameExifField]
    /// 参数行的「词 | 值」写法。
    public var labeled: Bool
    public var anchor: FrameAnchor
    /// 字号，占参考长度的比例。
    public var size: CGFloat
    public var role: FrameFontRole
    public var weight: FrameWeight
    public var color: LayoutColor
    /// 字距，占字号的倍数。
    public var tracking: CGFloat
    /// 旋转角度（度）。
    public var rotation: CGFloat
    public var uppercased: Bool
    /// 同组元素会被当成一个整体在锚点处垂直居中 —— 所以定焦机没有镜头信息时，
    /// 剩下的机型那行仍然居中，不会歪在一边。
    public var group: String?
    /// 不透明度 0–1。
    public var opacity: CGFloat
    /// 双标模板里「另一个标志没出现」时，换到这个位置。
    public var soloAnchor: FrameAnchorOverride?

    public init(
        content: String? = nil,
        fields: [FrameExifField] = [],
        labeled: Bool = false,
        anchor: FrameAnchor = FrameAnchor(),
        size: CGFloat = 0.02,
        role: FrameFontRole = .grotesk,
        weight: FrameWeight = .regular,
        color: LayoutColor = .frameInk,
        tracking: CGFloat = 0,
        rotation: CGFloat = 0,
        uppercased: Bool = false,
        group: String? = nil,
        opacity: CGFloat = 1,
        soloAnchor: FrameAnchorOverride? = nil
    ) {
        self.content = content
        self.fields = fields
        self.labeled = labeled
        self.anchor = anchor
        self.size = size
        self.role = role
        self.weight = weight
        self.color = color
        self.tracking = tracking
        self.rotation = rotation
        self.uppercased = uppercased
        self.group = group
        self.opacity = opacity
        self.soloAnchor = soloAnchor
    }
}

/// 一枚品牌标志。
public struct FrameLogoElement: Sendable, Equatable {
    /// 模板点名的变体 id（`symbol` / `wordmark` / `lockup`）；nil = 按形态挑。
    public var variantID: String?
    public var kind: FrameLogoKind
    public var anchor: FrameAnchor
    /// 高度，占参考长度的比例（再乘变体自己的 `heightFactor`）。
    public var size: CGFloat
    /// 染色。nil = 用变体自带的标志色，没有就接近黑。
    public var color: LayoutColor?
    /// 品牌没有这个形态时：true = 跳过，false = 降级到别的形态。
    public var strict: Bool
    /// 不透明度 0–1。
    public var opacity: CGFloat
    /// 双标模板里「另一个标志没出现」时，换到这个位置。
    public var soloAnchor: FrameAnchorOverride?

    public init(
        variantID: String? = nil,
        kind: FrameLogoKind = .symbol,
        anchor: FrameAnchor = FrameAnchor(region: .bottom, align: .end, position: .center),
        size: CGFloat = 0.05,
        color: LayoutColor? = nil,
        strict: Bool = false,
        opacity: CGFloat = 1,
        soloAnchor: FrameAnchorOverride? = nil
    ) {
        self.variantID = variantID
        self.kind = kind
        self.anchor = anchor
        self.size = size
        self.color = color
        self.strict = strict
        self.opacity = opacity
        self.soloAnchor = soloAnchor
    }
}

public enum FrameElement: Sendable, Equatable {
    case text(FrameTextElement)
    case logo(FrameLogoElement)

    var soloAnchor: FrameAnchorOverride? {
        switch self {
        case .text(let text): return text.soloAnchor
        case .logo(let logo): return logo.soloAnchor
        }
    }
}

/// 锚点的局部覆盖。「双标」模板里只剩一个标志时要挪位，只改需要的字段。
public struct FrameAnchorOverride: Sendable, Equatable {
    public var region: FrameAnchor.Region?
    public var align: FrameAnchor.Align?
    public var position: FrameAnchor.Position?
    public var inset: CGFloat?
    public var dy: CGFloat?
    public var dx: CGFloat?

    public init(
        region: FrameAnchor.Region? = nil,
        align: FrameAnchor.Align? = nil,
        position: FrameAnchor.Position? = nil,
        inset: CGFloat? = nil,
        dy: CGFloat? = nil,
        dx: CGFloat? = nil
    ) {
        self.region = region
        self.align = align
        self.position = position
        self.inset = inset
        self.dy = dy
        self.dx = dx
    }
}

extension FrameAnchor {
    func applying(_ override: FrameAnchorOverride?) -> FrameAnchor {
        guard let override else { return self }
        var result = self
        if let region = override.region { result.region = region }
        if let align = override.align { result.align = align }
        if let position = override.position { result.position = position }
        if let inset = override.inset { result.inset = inset }
        if let dy = override.dy { result.dy = dy }
        if let dx = override.dx { result.dx = dx }
        return result
    }
}

/// 照片上的压暗层，给「图内叠加」那一族用 —— 白字直接压在亮照片上是读不出来的。
public struct FrameScrim: Sendable, Equatable {
    public enum Edge: String, Sendable, CaseIterable {
        case bottom, top
    }
    /// 从哪一边开始压暗。
    public var edge: Edge
    /// 压暗色的起点不透明度（贴着照片那头）。
    public var fromOpacity: CGFloat
    /// 终点不透明度（贴着画布边缘那头）。
    public var toOpacity: CGFloat
    /// 占画布高度的比例。
    public var height: CGFloat
    public var color: LayoutColor

    public init(
        edge: Edge = .bottom,
        fromOpacity: CGFloat = 0,
        toOpacity: CGFloat = 0.5,
        height: CGFloat = 0.32,
        color: LayoutColor = .black
    ) {
        self.edge = edge
        self.fromOpacity = fromOpacity
        self.toOpacity = toOpacity
        self.height = height
        self.color = color
    }
}

/// 模板家族，界面按它分组。
public enum FrameFamily: String, Sendable, CaseIterable, Identifiable {
    /// 照片下面一条信息条。
    case bar
    /// 四边留白。
    case margin
    /// 压在照片里。
    case overlay
    /// 杂志封面。
    case editorial
    /// 两个标志。
    case dual
    /// 侧边竖条。
    case vertical

    public var id: String { rawValue }
}

/// 一个相框模板 = 画布处理（留白 + 底色）+ 一组锚定元素。
public struct FrameTemplate: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let family: FrameFamily
    public let padding: FramePadding
    public let background: LayoutColor
    /// 压在照片上的渐隐层（只有「图内叠加」那一族用）。
    public let scrim: FrameScrim?
    public let elements: [FrameElement]

    public init(
        id: String,
        name: String,
        family: FrameFamily,
        padding: FramePadding,
        background: LayoutColor,
        scrim: FrameScrim? = nil,
        elements: [FrameElement]
    ) {
        self.id = id
        self.name = name
        self.family = family
        self.padding = padding
        self.background = background
        self.scrim = scrim
        self.elements = elements
    }
}

extension LayoutColor {
    /// 相框信息条上的主文字色。
    public static let frameInk = LayoutColor(red: 0x1A, green: 0x1A, blue: 0x1A)
    /// 相框上的次要文字色。
    public static let frameSub = LayoutColor(red: 0x9A, green: 0x9A, blue: 0x9A)
    /// 深色信息条上的主文字色。
    public static let frameLight = LayoutColor(red: 0xF4, green: 0xF4, blue: 0xF4)
    /// 深色信息条上的次要文字色。
    public static let frameDim = LayoutColor(red: 0x8A, green: 0x8A, blue: 0x8A)
    /// 单色标志在浅底模板上的默认染色。
    public static let frameLogoTint = LayoutColor(red: 0x14, green: 0x14, blue: 0x14)
}
