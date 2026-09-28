import SwiftUI

/// 查看器的配色。
///
/// 查看器默认是「深色 lightbox」—— 周围一圈白会削弱照片的对比感，这也是 iOS 相册、
/// Lightroom 一类工具的做法。但整体外观可以全局切换（跟随系统 / 浅色 / 深色），
/// 所以这里把查看器用到的颜色收成一套主题：深色那套是原来的值，浅色那套是
/// 「纸白 + 深字」，两边语义一一对应。
///
/// 用 `@Environment(\.colorScheme)` 取当前生效的外观 —— `NSApp.appearance` 一改，
/// 这里就跟着变，不用自己再传一遍状态。
struct ViewerTheme: Equatable {
    /// 底层画布（照片周围的底色）。
    let canvas: Color
    /// 顶栏、侧栏的浅色叠层。
    let bar: Color
    /// 信息栏在照片上的压暗层。
    let panel: Color
    /// 发丝分隔线。
    let hairline: Color
    /// 主要文字（摘要、行值）。
    let primary: Color
    /// 次要文字（分组标题）。
    let secondary: Color
    /// 更淡的说明文字（「正在读取元数据…」）。
    let faint: Color
    /// 图标圆底。
    let circle: Color
    /// 图标圆底：悬停 / 开启。
    let circleActive: Color
    /// 关闭状态的图标与文字。
    let inactive: Color
    /// 开启状态。
    let active: Color
    /// 缩略图条的底。
    let strip: Color

    static let dark = ViewerTheme(
        canvas: Color(white: 0.06),
        bar: Color.white.opacity(0.03),
        panel: Color.black.opacity(0.28),
        hairline: Color.white.opacity(0.10),
        primary: Color.white.opacity(0.92),
        secondary: Color.white.opacity(0.40),
        faint: Color.white.opacity(0.45),
        circle: Color.white.opacity(0.06),
        circleActive: Color.white.opacity(0.18),
        inactive: Color.white.opacity(0.5),
        active: Color.white,
        strip: Color.black.opacity(0.18))

    static let light = ViewerTheme(
        canvas: Color(white: 0.93),
        bar: Color.black.opacity(0.03),
        panel: Color.white.opacity(0.55),
        hairline: Color.black.opacity(0.12),
        primary: Color.black.opacity(0.88),
        secondary: Color.black.opacity(0.45),
        faint: Color.black.opacity(0.45),
        circle: Color.black.opacity(0.06),
        circleActive: Color.black.opacity(0.14),
        inactive: Color.black.opacity(0.45),
        active: Color.black.opacity(0.85),
        strip: Color.white.opacity(0.5))

    static func resolve(_ scheme: ColorScheme) -> ViewerTheme {
        scheme == .dark ? .dark : .light
    }
}

extension EnvironmentValues {
    /// 当前查看器主题。视图里 `@Environment(\.viewerTheme)` 直接拿。
    var viewerTheme: ViewerTheme {
        ViewerTheme.resolve(colorScheme)
    }
}
