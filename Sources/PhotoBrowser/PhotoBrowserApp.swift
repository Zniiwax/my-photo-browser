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
        // 排版自检：PhotoBrowser --selftest-layout <文件夹>
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-layout") {
            let path = CommandLine.arguments.count > index + 1
                ? CommandLine.arguments[index + 1]
                : FileManager.default.currentDirectoryPath
            LayoutSelfTest.run(folderPath: path)
        }
        // 相框自检：PhotoBrowser --selftest-frames [文件夹]
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-frames") {
            let next = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : nil
            FrameSelfTest.run(folderPath: next?.hasPrefix("-") == true ? nil : next)
        }
        // 手写贴纸自检：PhotoBrowser --selftest-sticker <手写图> [照片文件夹]
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-sticker") {
            let sticker = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : nil
            guard let sticker, !sticker.hasPrefix("-") else {
                print("用法：PhotoBrowser --selftest-sticker <白底黑字的手写图> [照片文件夹]")
                exit(64)
            }
            let folder = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : nil
            StickerSelfTest.run(
                stickerPath: sticker, folderPath: folder?.hasPrefix("-") == true ? nil : folder)
        }
        // 连拍阈值校准：PhotoBrowser --selftest-burst <文件夹>
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-burst") {
            let path = CommandLine.arguments.count > index + 1
                ? CommandLine.arguments[index + 1]
                : FileManager.default.currentDirectoryPath
            BurstSelfTest.run(folderPath: path)
        }
        // 整理 / 孤儿 RAW 自检：PhotoBrowser --selftest-organizer <文件夹> [目标文件夹] [execute]
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-organizer") {
            let path = CommandLine.arguments.count > index + 1
                ? CommandLine.arguments[index + 1]
                : FileManager.default.currentDirectoryPath
            let destination = CommandLine.arguments.count > index + 2
                ? CommandLine.arguments[index + 2]
                : nil
            let execute = CommandLine.arguments.count > index + 3
                && CommandLine.arguments[index + 3] == "execute"
            OrganizerSelfTest.run(folderPath: path, destinationPath: destination, execute: execute)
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
    /// 必须是 ObservedObject：用 `let` 的话菜单项只在 App 首次构建时算一次，
    /// `disabled(...)` 会一直停在启动那一刻的状态。
    @ObservedObject var state: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("添加文件夹…") { state.chooseFolder() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            Button("重新扫描") { state.rescan() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(state.roots.isEmpty)

            Button("关闭工作区") { state.closeFolder() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(state.roots.isEmpty)

            Button("搜索") { state.focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(state.allItems.isEmpty)

            Divider()

            Button("AI 编辑") { state.openAIStudio() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!state.hasSelection)

            Divider()

            Button("整理文件夹…") { state.openOrganizer() }
                .keyboardShortcut("o", modifiers: [.command, .shift])

            Button("清理孤儿 RAW…") { state.confirmDeleteOrphanRaws() }
                .disabled(state.orphanRawCount == 0)
                .help("RAW 还在、但同组的压缩 RAW 已经删掉的那些文件")
        }
        CommandGroup(after: .toolbar) {
            Toggle("工作区栏", isOn: Binding(
                get: { state.showSidebar },
                set: { state.showSidebar = $0 }))
                .keyboardShortcut("s", modifiers: [.command, .option])

            Toggle("信息栏", isOn: Binding(
                get: { state.showInspector },
                set: { state.showInspector = $0 }))
                .keyboardShortcut("i", modifiers: [.command, .option])

            Divider()

            Picker("外观", selection: Binding(
                get: { state.appearance },
                set: { state.appearance = $0 })) {
                ForEach(AppearanceMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }

            Divider()

            Toggle("显示视频", isOn: Binding(
                get: { state.showVideos },
                set: { state.showVideos = $0 }))

            Toggle("RAW / JPEG 成对删除", isOn: Binding(
                get: { state.deletePairedRawJPEG },
                set: { state.deletePairedRawJPEG = $0 }))

            Picker("排序", selection: Binding(
                get: { state.sortMode },
                set: { state.sortMode = $0 })) {
                ForEach(AppState.SortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Picker("顺序", selection: Binding(
                get: { state.sortOrder },
                set: { state.sortOrder = $0 })) {
                ForEach(MediaSortOrder.allCases) { order in
                    Text(order.title).tag(order)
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
        // 替换掉系统默认的剪贴板组：本 App 没有可编辑文本，而系统自带的
        // 「全选」会占着 ⌘A 且永远禁用，导致我们自己的全选拿不到这个快捷键。
        CommandGroup(replacing: .pasteboard) {
            Button("全选") { state.selectAll() }
                .keyboardShortcut("a", modifiers: .command)
                .disabled(state.roots.isEmpty)

            Divider()

            Button("移到废纸篓") { state.deleteFromContext() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!state.canDeleteFromContext)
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
        // 启动时把上次选的外观应用上（AppState 初始化时 NSApp 可能还没准备好）。
        AppState.shared.appearance.apply()
        // 命令行传入文件夹时立即打开，不依赖 SwiftUI 的 onAppear 时机。
        AppState.shared.openInitialFolderFromCommandLine()
    }
}
