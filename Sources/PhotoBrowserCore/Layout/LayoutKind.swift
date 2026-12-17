import Foundation

/// 排版。取值沿用 `compose.py --layout`，方便和 skill 版对齐。
public enum LayoutKind: String, CaseIterable, Sendable, Identifiable {
    case colorBlockSingle = "color-block-single"
    case insetPhoto = "inset-photo"
    case scatterCollage = "scatter-collage"
    case threeBand = "three-band"
    case filmstrip
    case stitch
    case frame
    case mixedPack = "mixed-pack"

    public var id: String { rawValue }
}

/// 一个排版对输入照片张数的要求。
public struct LayoutInputRule: Sendable, Equatable {
    /// 界面下限：少于这么多张，这个排版在选择列表里置灰。
    ///
    /// 这是**合理使用的下限**，不是引擎的能力边界 —— 引擎比这宽容（见 `LayoutKind.engineMinimumSources`），
    /// 但界面上不该提供一个注定难看的结果。
    public let minimum: Int
    /// 推荐张数。够了下限但没到推荐值时，只给提示，不拦。
    public let recommended: Int
    /// 上限：多出来的照片会被忽略。
    public let maximum: Int?
    /// true = 每张输入各出一张成品（1:1），选中多张就是批量；
    /// false = 一组输入只出一张（N:1）。
    public let perInput: Bool

    public init(minimum: Int, recommended: Int, maximum: Int?, perInput: Bool) {
        self.minimum = minimum
        self.recommended = recommended
        self.maximum = maximum
        self.perInput = perInput
    }

    /// 这个张数能不能选这个排版。
    public func canSelect(count: Int) -> Bool {
        count >= minimum
    }

    /// 还差几张才够下限；够了下限返回 0。
    public func shortfall(count: Int) -> Int {
        max(0, minimum - count)
    }
}

extension LayoutKind {

    /// 这个排版有没有一块「取自照片的色」（色块 / 底色 / 色带）。
    /// 03 的背景是压暗的照片、05 的条缝是固定的深色，都不属于这一类。
    public var usesSampledColor: Bool {
        switch self {
        case .colorBlockSingle, .insetPhoto, .threeBand: return true
        case .scatterCollage, .filmstrip, .stitch, .frame, .mixedPack: return false
        }
    }

    /// 引擎本身的底线。各排版都有兜底方案（从同一张里截几块 / 循环复用），
    /// 所以只要有一张就能出图 —— CLI 自检和 skill 走的就是这条路，
    /// 界面不提供这种结果。
    public static let engineMinimumSources = 1

    public var inputRule: LayoutInputRule {
        switch self {
        case .colorBlockSingle:
            // 单图排版：多选时是「每张各出一张」，所以单独选一张才有意义。
            return LayoutInputRule(minimum: 1, recommended: 1, maximum: 1, perInput: true)
        case .insetPhoto:
            return LayoutInputRule(minimum: 1, recommended: 1, maximum: 1, perInput: true)
        case .scatterCollage:
            // 1 张底图 + 最少 1 张小图。2 张就能排（小图按需要循环复用）。
            return LayoutInputRule(minimum: 2, recommended: 5, maximum: 7, perInput: false)
        case .threeBand:
            // 1 张大图 + 正好 3 张小图条，没有「少给」的合理形态。
            return LayoutInputRule(minimum: 4, recommended: 4, maximum: 4, perInput: false)
        case .filmstrip:
            // 默认 3 条；2 张起就能用 —— 不够条数时按顺序循环复用（界面会提示）。
            return LayoutInputRule(minimum: 2, recommended: 3, maximum: 3, perInput: false)
        case .stitch:
            // 长图拼接：2 张起，没有上限 —— 段数多了会按上限自动收窄整条长图。
            return LayoutInputRule(minimum: 2, recommended: 6, maximum: nil, perInput: false)
        case .frame:
            // 给单张照片加相框，每张各出一张。
            return LayoutInputRule(minimum: 1, recommended: 1, maximum: 1, perInput: true)
        case .mixedPack:
            // 横竖混拼：一组照片出一张，截图里的玩法是 1–72 张。
            return LayoutInputRule(minimum: 2, recommended: 4, maximum: 72, perInput: false)
        }
    }
}

/// 规划排版时产生的提示。Core 只给类型，文案由界面层补。
public enum LayoutNoteKind: Sendable, Equatable {
    /// 张数低于推荐值，会走兜底方案。
    case belowRecommended(selected: Int, recommended: Int)
    /// 照片多于上限，多出来的被忽略。
    case truncated(used: Int, ignored: Int)
    /// 从同一张照片里截几块当小图。
    case tilesDerivedFromSinglePhoto
    /// 把大图横切三段当小图条。
    case stripSplitFromSinglePhoto
    /// 照片不够条数，循环复用。
    case framesReused
    /// 参数把某块区域挤没了，已按最小尺寸处理。
    case clampedGeometry
}
