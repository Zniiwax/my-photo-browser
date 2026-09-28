import SwiftUI
import AppKit

/// 「系统常显滚动条」时，滚动条是占布局宽度的那一种（legacy）。
///
/// SwiftUI 在 macOS 上这里有个坑：给 ScrollView 的宽度是 A 时，承载它的平台视图会变成
/// A + 一条滚动条宽 —— 多出来的那条是加在**分配范围之外**的。于是滚动条被画到布局外面：
/// 压住隔壁的右栏（鼠标事件归右栏，于是「看得见、拖不动」），
/// 或者干脆被推出窗口右边（于是「看不见滚动条」）。
///
/// 这里的做法：在滚动视图外面先让出那条宽度 —— 让出的内容更窄，平台视图加回那条宽度后
/// 正好铺满自己分到的位置，滚动条也就回到自己这一侧的右边缘上，看得见、也拖得动。
enum ScrollerMetrics {
    /// 当前系统偏好下，滚动条要占的宽度（浮层式滚动条不占宽，返回 0）。
    ///
    /// 系统偏好改了会来通知，`ScrollerFitted` 会跟着重新算。
    static var reservedWidth: CGFloat {
        guard NSScroller.preferredScrollerStyle == .legacy else { return 0 }
        return NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
    }
}

/// 让里面的滚动视图给「常显滚动条」让出那条宽度。
struct ScrollerFitted<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var reserved = ScrollerMetrics.reservedWidth

    var body: some View {
        GeometryReader { proxy in
            content
                .frame(width: max(0, proxy.size.width - reserved))
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            reserved = ScrollerMetrics.reservedWidth
        }
    }
}
