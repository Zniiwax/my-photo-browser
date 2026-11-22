import SwiftUI
import AppKit

/// AirDrop 分享。
///
/// 用系统的 `NSSharingServicePicker` —— AirDrop 没有可以直接调用的接口，
/// 只能弹系统的分享面板让用户选人/选设备。这条路的好处是：
/// 走的是系统的分享机制，iPhone、iPad、Mac 都能收，用户不用装任何东西。
///
/// 为什么做成 `NSViewRepresentable`：分享面板要**锚在一个具体的视图上**
/// 才能弹出来（不然不知道该从哪儿冒出来）。SwiftUI 里没有这个概念，
/// 所以得先有一个 `NSView` 当锚点。
struct AirDropPicker: NSViewRepresentable {

    /// 要分享的文件。
    let urls: [URL]
    /// 每次 +1 就弹一次面板。用它当「触发器」，比在按钮里手动调 picker 稳。
    let trigger: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.trigger = trigger
        context.coordinator.show(urls: urls, in: nsView)
    }

    /// 持有 picker —— 它必须活到面板关掉为止，否则面板会凭空消失。
    final class Coordinator {
        var anchor: NSView?
        var trigger = 0
        private var picker: NSSharingServicePicker?

        func show(urls: [URL], in view: NSView) {
            guard !urls.isEmpty else { return }
            guard trigger != 0 else { return }
            guard picker == nil else { return }   // 已经在弹了，不重复弹
            let picker = NSSharingServicePicker(items: urls)
            self.picker = picker
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
            // 面板关掉之后放开引用，下一次才能再弹。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.picker = nil
            }
        }
    }
}

/// 触发一次 AirDrop 分享的按钮。
///
/// 放在「已选中 N 项」那一栏里 —— 分享的是**选中项**；
/// 没有选中时分享的是**当前筛选出来的那些**。
struct AirDropButton: View {
    /// 要分享的文件。
    let urls: [URL]
    /// 按钮上显示的说明。
    let title: String

    @State private var trigger = 0

    var body: some View {
        Button {
            trigger += 1
        } label: {
            Label(title, systemImage: "airplayaudio")
                .font(DS.Text.primary)
        }
        .buttonStyle(.borderless)
        .disabled(urls.isEmpty)
        .help("用 AirDrop 把这些文件发到附近的设备")
        // 锚点用 overlay 而不是 background：background 里的 `NSView` 会吃掉鼠标事件，
        // 按钮就点不动了。`allowsHitTesting(false)` 让它只当锚点。
        .overlay(
            AirDropPicker(urls: urls, trigger: trigger)
                .allowsHitTesting(false)
        )
    }
}

/// 从菜单里发起分享（菜单没有视图可锚，就用窗口的内容视图）。
@MainActor
enum AirDropSharer {

    private static var picker: NSSharingServicePicker?

    /// 弹出 AirDrop 面板。
    /// - Returns: 有没有成功弹出来（没素材、或没有窗口，就弹不了）。
    static func share(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        guard let view = NSApp.keyWindow?.contentView else { return false }
        let picker = NSSharingServicePicker(items: urls)
        self.picker = picker
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            self.picker = nil
        }
        return true
    }
}
