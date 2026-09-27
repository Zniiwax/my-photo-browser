import SwiftUI

/// 界面 token。字号、圆角、间距、表面色只在这里定义，其它文件一律从这里取。
///
/// 之前字号散成 14 种、圆角 5 种、同一层表面用了三种写法，每个决定单看都合理，
/// 堆起来就没有节奏，那正是「简陋」的来源。收敛成一套 token 比换一张皮更管用。
///
/// 配色仍然跟随系统语义色（primary / secondary / accentColor / 材质），
/// 浅色、深色、强调色切换都还是原生的，不用自己维护两套。
enum DS {

    /// 字号。层级从大到小：display → title → primary → secondary → caption。
    enum Text {
        /// 空状态的大标题。
        static let display: Font = .system(size: 20, weight: .semibold)
        /// 窗口与面板标题。
        static let title: Font = .system(size: 15, weight: .semibold)

        /// 文件名、按钮、面板项。
        static let primary: Font = .system(size: 12)
        static let primaryEmphasis: Font = .system(size: 12, weight: .medium)

        /// 副标题、参数名。
        static let secondary: Font = .system(size: 11)
        static let secondaryEmphasis: Font = .system(size: 11, weight: .semibold)

        /// 说明、提示、元信息。
        static let caption: Font = .system(size: 10)
        static let captionEmphasis: Font = .system(size: 10, weight: .semibold)

        /// 极小字形：上下箭头、叉号这类图标按钮。
        static let glyph: Font = .system(size: 9, weight: .semibold)
        /// 工具栏图标。
        static let icon: Font = .system(size: 12, weight: .medium)
        /// 单元格里的失败占位图标等。
        static let iconLarge: Font = .system(size: 16)
        /// 空状态的大图标。
        static let illustration: Font = .system(size: 34, weight: .light)

        /// 数字用等宽，滚动时不会左右跳。
        static let primaryNumber: Font = .system(size: 12).monospacedDigit()
        static let secondaryNumber: Font = .system(size: 11).monospacedDigit()
        static let captionNumber: Font = .system(size: 10).monospacedDigit()
    }

    /// 圆角。三档：小件、面板、大块。
    enum Radius {
        static let small: CGFloat = 4
        static let panel: CGFloat = 8
        static let large: CGFloat = 10
    }

    /// 间距。4 的倍数。
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    /// 浅色层（窗口、面板）上的表面与状态。
    /// 全部基于系统语义色，深浅模式自动跟随。
    enum Surface {
        /// 主内容区：照片墙、预览。整个界面最亮（浅色）/ 最深（深色）的一层。
        static let canvas = Color(nsColor: .windowBackgroundColor)
        /// 面板：侧栏、参数列。比内容区低一层，靠发丝边和内容分开。
        /// 之前是 0.025，几乎看不出来 —— 界面糊成一整块就出在这个值上。
        static let panel = Color.primary.opacity(0.045)
        /// 卡片与控件底。
        static let card = Color.primary.opacity(0.07)
        /// 悬停。
        static let hover = Color.primary.opacity(0.10)
        /// 选中。
        static let selected = Color.accentColor.opacity(0.12)
        /// 发丝边框。所有 0.5 与 1pt 的分隔线都用它。
        static let hairline = Color.primary.opacity(0.08)
        /// 更实的边框：输入框、选中圈。
        static let border = Color.primary.opacity(0.16)
    }

    /// 深色层（查看器）上的图标与控件。这一层本来就是白字深底，
    /// 所以单独一组，不跟浅色层混用。
    enum OnDark {
        /// 动作按钮的图标：删除、排版。
        static let action = Color.white.opacity(0.85)
        /// 开关打开、主要动作。
        static let active = Color.white
        /// 开关关闭。不要拿它当动作按钮的颜色，那会显得像禁用。
        static let inactive = Color.white.opacity(0.5)
        /// 图标圆底。
        static let circle = Color.white.opacity(0.06)
        /// 图标圆底：悬停或开启。
        static let circleActive = Color.white.opacity(0.18)
        /// 发丝分隔。
        static let hairline = Color.white.opacity(0.10)
        /// 查看器底色。
        static let background = Color(white: 0.06)
        /// 顶栏与侧栏的浅色叠层。
        static let bar = Color.white.opacity(0.03)
    }
}
