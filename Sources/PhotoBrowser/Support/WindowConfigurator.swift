import SwiftUI
import AppKit
import PhotoBrowserCore

/// 主窗口当前的尺寸。`WindowConfigurator` 每次布局时更新它。
///
/// 想拿主窗口尺寸的地方（排版面板算 sheet 大小）不能依赖 `NSApp.keyWindow`：
/// 构建 sheet 内容时它常常是 nil，或者已经指向 sheet 自己。
enum MainWindowSize {
    @MainActor static var current: CGSize?
}

/// 配置主窗口：原生交通灯按钮 + 记忆窗口尺寸位置。
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { configure(nsView.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        // 排版面板要按主窗口的大小定 sheet 尺寸 —— 在那儿拿 NSApp.keyWindow 常常是 nil。
        MainWindowSize.current = window.frame.size
        // 全局外观：除了 `NSApp.appearance`，窗口自己也设一遍。
        // 只设 NSApp 的话，SwiftUI 已经建好的那个窗口不一定跟着变（启动时尤其如此）。
        let mode = AppState.shared.appearance
        if window.appearance?.name != mode.appearance?.name {
            window.appearance = mode.appearance
        }
        if window.title != "Photo Browser" {
            window.title = "Photo Browser"
        }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 660, height: 480)
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        if window.frameAutosaveName != AppPersistence.windowFrameAutosaveName {
            window.setFrameAutosaveName(AppPersistence.windowFrameAutosaveName)
        }
        // 仅用于视觉验证：PB_APPEARANCE=dark / light 强制窗口外观。
        if let style = ProcessInfo.processInfo.environment["PB_APPEARANCE"] {
            let name: NSAppearance.Name = style == "dark" ? .darkAqua : .aqua
            let appearance = NSAppearance(named: name)
            if window.appearance?.name != name { window.appearance = appearance }
            if NSApp.appearance?.name != name { NSApp.appearance = appearance }
        }
    }
}

/// 切换全屏。
enum WindowHelper {
    static func toggleFullScreen() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        window.toggleFullScreen(nil)
    }
}
