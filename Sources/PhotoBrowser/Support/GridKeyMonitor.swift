import AppKit

/// 网格上的键盘操作。
///
/// 和查看器一样用局部事件监听，不依赖 SwiftUI 的焦点：照片墙里没有可聚焦控件，
/// 靠 `.focusable()` 抢焦点会和滚动、单击选中互相打架。
///
/// 分工（查看器里另有一套，各管一段，不冲突）：
/// - 网格里 `←→` = 换选中，`↑↓` = 上下换一行
/// - `回车` = 进查看器（认真看）
/// - `空格` = 快速查看浮层（瞄一眼）
/// - `⎋` = 收起浮层 / 取消选中
@MainActor
final class GridKeyMonitor {
    /// `offset` 已经按「一行有多少列」算好了。
    var onMove: ((Int) -> Void)?
    /// 浮层开着时的翻页 —— 和网格里的「换选中」是两回事，所以单独一个回调。
    var onOverlayMove: ((Int) -> Void)?
    var onOpen: (() -> Void)?
    var onQuickLook: (() -> Void)?
    var onCancel: (() -> Void)?
    /// 当前一行有多少列 —— ↑↓ 要知道跳几张。
    var columnCount: (() -> Int)?
    /// 现在该不该由网格接管键盘（查看器开着、排版面板开着、正在打字时都不该）。
    var isActive: (() -> Bool)?
    /// 快速查看浮层开着时，空格和 ⎋ 归它用。
    var hasOverlay: (() -> Bool)?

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
        // 系统组合键（⌘A / ⌘⌫ 这些）交回系统处理。
        if event.modifierFlags.contains(.command) { return false }
        // 浮层开着时，方向键翻**浮层**（以前这里会漏到网格上，看起来像「动的是外面那一层」）。
        if hasOverlay?() == true {
            switch event.keyCode {
            case 49, 53: onCancel?(); return true             // 空格 / ⎋ 关浮层
            case 36, 76: onOpen?(); return true               // 回车 → 带着这张进查看器
            case 123, 126: onOverlayMove?(-1); return true    // ← / ↑
            case 124, 125: onOverlayMove?(1); return true     // → / ↓
            default: return false                             // 其余键不拦
            }
        }

        let columns = max(1, columnCount?() ?? 1)
        switch event.keyCode {
        case 123: onMove?(-1); return true                    // ←
        case 124: onMove?(1); return true                     // →
        case 126: onMove?(-columns); return true              // ↑
        case 125: onMove?(columns); return true               // ↓
        case 49: onQuickLook?(); return true                  // 空格
        case 53: onCancel?(); return true                     // ⎋
        case 36, 76: onOpen?(); return true                   // 回车 / 小键盘回车
        default: return false
        }
    }
}
