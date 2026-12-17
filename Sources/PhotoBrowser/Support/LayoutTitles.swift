import Foundation
import PhotoBrowserCore

/// 打开排版面板的一次请求。
struct LayoutStudioRequest: Identifiable {
    let id = UUID()
    /// 素材，按用户选中的顺序 —— 顺序是入参的一部分。
    let items: [MediaItem]
    let kind: LayoutKind
}

extension LayoutKind {

    /// 排版在界面上的名字。
    var title: String {
        switch self {
        case .colorBlockSingle: return "色块 + 单图"
        case .insetPhoto: return "内缩单图"
        case .scatterCollage: return "散落拼贴"
        case .threeBand: return "三段式"
        case .filmstrip: return "胶片条"
        case .stitch: return "长图拼接"
        case .frame: return "相机相框"
        case .mixedPack: return "横竖混拼"
        }
    }

    /// 一句话说明，放在名字下面。
    var subtitle: String {
        switch self {
        case .colorBlockSingle: return "上一块取自照片的纯色，下面满宽"
        case .insetPhoto: return "照片内缩居中，四边留白"
        case .scatterCollage: return "压暗的底图 + 几张散落的小图"
        case .threeBand: return "上小图条 · 中色带 · 下大图"
        case .filmstrip: return "几张宽画幅纵向叠起来"
        case .stitch: return "几张原比例照片竖着拼成一条长图"
        case .frame: return "照片加留白，配上机型和曝光参数"
        case .mixedPack: return "横图竖图一起拼，每张不裁不拉伸"
        }
    }

    /// 第 1 张照片在这个排版里扮演的角色。没有特殊角色时返回 nil。
    var primaryRoleTitle: String? {
        switch self {
        case .scatterCollage: return "底图"
        case .threeBand: return "大图"
        case .filmstrip: return "第 1 条"
        case .stitch: return "第 1 段"
        default: return nil
        }
    }

    /// 这个排版要几张，写成一行。
    var requirementText: String {
        let rule = inputRule
        if rule.perInput { return "1 张起" }
        if let maximum = rule.maximum, maximum != rule.minimum {
            return "\(rule.minimum)–\(maximum) 张"
        }
        return "\(rule.minimum) 张"
    }
}

extension LayoutNoteKind {

    /// 提示文案。
    var message: String {
        switch self {
        case .belowRecommended(let selected, let recommended):
            // 不再说「会用兜底方案凑」：散落拼贴现在按实际张数摆，不会硬凑格子。
            return "只选了 \(selected) 张，这个排版推荐 \(recommended) 张。"
        case .truncated(let used, let ignored):
            return "只用了前 \(used) 张，另外 \(ignored) 张没用上。"
        case .tilesDerivedFromSinglePhoto:
            return "会从这一张照片里截几块当小图。"
        case .stripSplitFromSinglePhoto:
            return "会把大图横切三段当小图条。"
        case .framesReused:
            return "照片不够条数，会循环复用。"
        case .clampedGeometry:
            return "当前参数把某块挤没了，已按最小尺寸处理。"
        }
    }
}

extension LayoutOptions.Ratio {
    var title: String {
        switch self {
        case .auto: return "跟照片一致"
        case .r3x4: return "3:4"
        case .r4x5: return "4:5"
        case .r1x1: return "1:1"
        case .r16x9: return "16:9"
        case .r9x16: return "9:16"
        }
    }
}

extension LayoutOptions.CanvasScale {
    var title: String {
        switch self {
        case .x1: return "1×"
        case .x2: return "2×"
        case .x3: return "3×"
        case .x4: return "4×"
        }
    }
}

extension FrameFamily {
    var title: String {
        switch self {
        case .bar: return "信息条"
        case .margin: return "留白"
        case .overlay: return "图内叠加"
        case .editorial: return "杂志封面"
        case .dual: return "双标"
        case .vertical: return "竖排"
        }
    }
}
