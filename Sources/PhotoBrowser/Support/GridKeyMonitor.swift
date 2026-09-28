import AppKit
import PhotoBrowserCore

/// 网格上的键盘操作。
///
/// 和查看器一样用局部事件监听，不依赖 SwiftUI 的焦点：照片墙里没有可聚焦控件，
/// 靠 `.focusable()` 抢焦点会和滚动、单击选中互相打架。
///
/// 分工（查看器里另有一套，各管一段，不冲突）：
/// - 网格里 `←→` = 换选中，`↑↓` = 上下换一行
/// - `回车` = 进查看器（认真看）
/// - `⎋` = 取消选中
/// - `0`–`5` = 打分，`P` = 保留，`X` = 淘汰，`U` = 清除旗标
@MainActor
final class GridKeyMonitor {
    /// `offset` 已经按「一行有多少列」算好了。
    var onMove: ((Int) -> Void)?
    var onOpen: (() -> Void)?
    var onCancel: (() -> Void)?
    var onRate: ((Int) -> Void)?
    var onFlag: ((PhotoFlag) -> Void)?
    /// 当前一行有多少列 —— ↑↓ 要知道跳几张。
    var columnCount: (() -> Int)?
    /// 现在该不该由网格接管键盘（查看器开着、排版面板开着、正在打字时都不该）。
    var isActive: (() -> Bool)?

    private var monitor: Any?

    func start() {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit {
        if Thread.isMainThread, let monitor { NSEvent.removeMonitor(monitor) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard isActive?() == true else { return false }
        // 正在输入框里打字（搜索框）时一律放行 —— 否则打「日落」的 j 会被当成换选中。
        if isTyping(in: event) { return false }
        // 系统组合键（⌘A / ⌘⌫ 这些）交回系统处理。
        if event.modifierFlags.contains(.command) { return false }
        let columns = max(1, columnCount?() ?? 1)
        switch event.keyCode {
        case 123: onMove?(-1); return true                    // ←
        case 124: onMove?(1); return true                     // →
        case 126: onMove?(-columns); return true              // ↑
        case 125: onMove?(columns); return true               // ↓
        case 53: onCancel?(); return true                     // ⎋
        case 36, 76: onOpen?(); return true                   // 回车 / 小键盘回车
        default: break
        }

        // 字母 / 数字键：打分与旗标（挑片时手不离键盘的那条路）
        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty else {
            return false
        }
        switch characters {
        case "0", "1", "2", "3", "4", "5":
            onRate?(Int(characters) ?? 0)
            return true
        case "p", "P":
            onFlag?(.pick)
            return true
        case "x", "X":
            onFlag?(.reject)
            return true
        case "u", "U":
            onFlag?(.none)
            return true
        default:
            return false
        }
    }

    /// 第一响应者是不是文本输入控件。
    private func isTyping(in event: NSEvent) -> Bool {
        guard let responder = event.window?.firstResponder else { return false }
        if responder is NSTextView { return true }
        if let responder = responder as? NSView,
           responder.isKind(of: NSTextField.self) { return true }
        return false
    }
}
