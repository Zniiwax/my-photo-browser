import Foundation

/// 轻量诊断日志。
///
/// 默认完全静默；需要排查时用 `--debug-log <文件> ` 启动（或设置 PB_DEBUG_LOG 环境变量）。
enum DebugLog {
    static let path: String? = {
        if let value = ProcessInfo.processInfo.environment["PB_DEBUG_LOG"], !value.isEmpty {
            return value
        }
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--debug-log"), index + 1 < arguments.count {
            return arguments[index + 1]
        }
        return nil
    }()

    static var enabled: Bool { path != nil }

    static func log(_ message: @autoclosure () -> String) {
        guard let path else { return }
        let text = "PB: " + message() + "\n"
        guard let data = text.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: path)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    /// 临时诊断通道：把关键事件写入 UserDefaults，
    /// 用 `defaults read local.photobrowser.app debugTrace` 读取。
    static func trace(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        var items = UserDefaults.standard.stringArray(forKey: "debugTrace") ?? []
        items.append(message())
        if items.count > 60 { items.removeFirst(items.count - 60) }
        UserDefaults.standard.set(items, forKey: "debugTrace")
    }
}
