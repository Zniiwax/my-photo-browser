import SwiftUI
import AppKit
import PhotoBrowserCore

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
