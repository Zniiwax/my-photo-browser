import SwiftUI
import AppKit
import PhotoBrowserCore

@main
struct PhotoBrowserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    init() {
        // 无界面自检：PhotoBrowser --selftest <文件夹>
        if let index = CommandLine.arguments.firstIndex(of: "--selftest") {
            let path = CommandLine.arguments.count > index + 1
                ? CommandLine.arguments[index + 1]
                : FileManager.default.currentDirectoryPath
            SelfTest.run(folderPath: path)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(state: state)
        }
        .defaultSize(width: 1320, height: 880)
        .commands { AppCommands(state: state) }
    }
}

/// 文件菜单：打开文件夹 / 重新扫描 / 关闭文件夹。
struct AppCommands: Commands {
    let state: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开文件夹…") { state.chooseFolder() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            Button("重新扫描") { state.rescan() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.folderURL == nil)

            Button("关闭文件夹") { state.closeFolder() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(state.folderURL == nil)
        }
        CommandGroup(after: .toolbar) {
            Toggle("显示视频", isOn: Binding(
                get: { state.showVideos },
                set: { state.showVideos = $0 }))

            Picker("排序", selection: Binding(
                get: { state.sortMode },
                set: { state.sortMode = $0 })) {
                ForEach(AppState.SortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Picker("显示密度", selection: Binding(
                get: { state.density },
                set: { state.density = $0 })) {
                ForEach(MasonryDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 支持把文件夹拖到 Dock 图标，或用“打开方式”交给本 App。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let folder = urls.compactMap({ DropResolver.folderURL(from: $0) }).first else { return }
        AppState.shared.openFolder(folder)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.flushPendingPersistence()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // 命令行传入文件夹时立即打开，不依赖 SwiftUI 的 onAppear 时机。
        AppState.shared.openInitialFolderFromCommandLine()
    }
}
