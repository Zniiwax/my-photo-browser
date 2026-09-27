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
    case regular
    case medium
    case semibold
    case bold

    public var isBold: Bool { self == .semibold || self == .bold }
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
        group: String? = nil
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
    }
}

public enum FrameElement: Sendable, Equatable {
    case text(FrameTextElement)
}

/// 一个相框模板 = 画布处理（留白 + 底色）+ 一组锚定元素。
public struct FrameTemplate: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let padding: FramePadding
    public let background: LayoutColor
    public let elements: [FrameElement]

    public init(
        id: String,
        name: String,
        padding: FramePadding,
        background: LayoutColor,
        elements: [FrameElement]
    ) {
        self.id = id
        self.name = name
        self.padding = padding
        self.background = background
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
}
