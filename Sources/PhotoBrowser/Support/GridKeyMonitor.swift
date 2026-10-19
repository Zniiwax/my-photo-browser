import AppKit
import PhotoBrowserCore

/// 网格上的键盘操作。
///
/// 和查看器一样用局部事件监听，不依赖 SwiftUI 的焦点：照片墙里没有可聚焦控件，
/// 靠 `.focusable()` 抢焦点会和滚动、单击选中互相打架。
///
/// 分工（查看器里另有一套，各管一段，不冲突）：
/// - 网格里 `←→` = 换选中，`↑↓` = 上下换一行
/// - `回车` / `空格` = 进查看器（同一个入口，空格是 Finder 快速查看的那个键）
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
        // 唯一的例外：搜索框空着、按的又是空格。
        //
        // 那多半是焦点自己飘进去了，用户想的还是「空格进查看器」。不例外就会死锁：
        // 空搜索框吃掉第一个空格 → 框里攒了一串看不见的空格（判空要 trim，网格看着正常）
        // → 往后每个空格都归它，用户再也没法用空格看大图。
        let typing = isTyping(in: event)
        let takeSpaceFromEmptyField = event.keyCode == 49 && isFocusedTextEmpty(in: event)
        if typing, !takeSpaceFromEmptyField { return false }
        // 系统组合键（⌘A / ⌘⌫ 这些）交回系统处理。
        if event.modifierFlags.contains(.command) { return false }
        let columns = max(1, columnCount?() ?? 1)
        switch event.keyCode {
        case 123: onMove?(-1); return true                    // ←
        case 124: onMove?(1); return true                     // →
        case 126: onMove?(-columns); return true              // ↑
        case 125: onMove?(columns); return true               // ↓
        case 49:                                              // 空格
            // ⌃⌥ 空格是 VoiceOver 的「激活」键，别拦。
            guard event.modifierFlags.intersection([.control, .option]).isEmpty else {
                return false
            }
            // 长按会连发。第一次已经把查看器打开了，后面那些重复事件会被查看器那套
            // 监听当成「退出」，看起来就是刚进去又弹出来 —— 所以吞掉但不再动作。
            if event.isARepeat { return true }
            // 这一个空格是从搜索框手里接过来的：顺手把焦点收回来，别让框一直亮着
            // （用户看到的就是「激活了输入框」）。
            if typing { event.window?.makeFirstResponder(nil) }
            onOpen?(); return true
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

    /// 焦点在文本控件里，但里面什么都没有（连空白都没有）。
    ///
    /// 判「空」要一起看空白：搜索框里攒了一串空格时，`isSearching` 是 trim 过才判的，
    /// 网格看着完全正常，只有这里能看出来「其实没在打字」。
    private func isFocusedTextEmpty(in event: NSEvent) -> Bool {
        guard let responder = event.window?.firstResponder else { return false }
        let text: String?
        if let view = responder as? NSTextView {
            text = view.string
        } else if let field = responder as? NSTextField {
            text = field.stringValue
        } else {
            text = nil
        }
        guard let text else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
