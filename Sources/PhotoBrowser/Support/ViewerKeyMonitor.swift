import AppKit

/// 查看器键盘与滚轮事件。
///
/// 使用局部事件监听（而不是焦点绑定），保证在沉浸式查看时
/// 无论焦点在哪里都能响应 ESC / 空格（退出）/ ← / → / 缩放等操作。
///
/// 空格和网格里是**同一个键的两端**：网格里空格进来，查看器里空格出去，
/// 也就是 Finder 快速查看那套开关。视频的播放 / 暂停因此让位给 K。
@MainActor
final class ViewerKeyMonitor {
    var onClose: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onTogglePlay: (() -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onFit: (() -> Void)?
    var onActualSize: (() -> Void)?
    var onFullScreen: (() -> Void)?
    var onToggleThumbnailStrip: (() -> Void)?
    var onToggleInfo: (() -> Void)?
    var onDelete: (() -> Void)?
    var onScrollZoom: ((CGFloat) -> Void)?
    var onSwipe: ((Bool) -> Void)?
    /// 鼠标是否停在左右面板上：是的话滚轮交给面板自己处理（滚列表），不再缩放图片。
    var isPointerOverPanel: (() -> Bool)?
    /// 查看器里的排版浮层是否开着。
    var isPopoverOpen: (() -> Bool)?
    /// 查看器所在的那个窗口。sheet / 弹窗是**另外的窗口**，它们的事件不该被这里拦下来。
    weak var viewerWindow: NSWindow?

    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var swipeAccumulator: CGFloat = 0
    private var lastSwipeTime: TimeInterval = 0

    func start() {
        stop()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self else { return event }
            return self.handleScroll(event) ? nil : event
        }
    }

    func stop() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        keyMonitor = nil
        scrollMonitor = nil
    }

    deinit {
        // AppKit 的移除操作只在主线程执行；其他情况交给 stop() 处理。
        if Thread.isMainThread {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        }
    }

    // MARK: - 键盘

    private func handleKey(_ event: NSEvent) -> Bool {
        guard isViewerEvent(event) else { return false }
        // 查看器里的排版浮层开着时不接键盘（和网格那边同一个坑：popover 不抢键盘焦点，
        // 按键照样发到主窗口，不挡住的话空格会在浮层后面把查看器关掉）。
        if isPopoverOpen?() == true { return false }
        // 系统级组合键交还系统处理。
        if event.modifierFlags.contains(.command) { return false }

        switch event.keyCode {
        case 53: onClose?(); return true                 // ESC
        case 123: onPrevious?(); return true             // ←
        case 124: onNext?(); return true                 // →
        case 126: onPrevious?(); return true             // ↑
        case 125: onNext?(); return true                 // ↓
        case 49:                                         // 空格 = 退出（和 ⎋ 一样，把空格做成「开关」）
            if event.isARepeat { return true }
            onClose?(); return true
        case 3: onFullScreen?(); return true             // F
        case 29: onFit?(); return true                   // 0
        case 18: onActualSize?(); return true            // 1
        case 24, 69: onZoomIn?(); return true            // = / 小键盘 +
        case 27, 78: onZoomOut?(); return true           // - / 小键盘 -
        case 51, 117: onDelete?(); return true           // ⌫ / forward delete
        default: break
        }

        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty else {
            return false
        }
        switch characters {
        case "+": onZoomIn?(); return true
        case "-", "_": onZoomOut?(); return true
        case "0": onFit?(); return true
        case "1": onActualSize?(); return true
        case "f", "F": onFullScreen?(); return true
        // 空格让给了「退出」，视频的播放 / 暂停挪到 K。
        case "k", "K": onTogglePlay?(); return true
        case "t", "T": onToggleThumbnailStrip?(); return true
        case "i", "I": onToggleInfo?(); return true
        default: return false
        }
    }

    // MARK: - 滚轮 / 触控板

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard isViewerEvent(event) else { return false }
        // 指针在侧栏上时，滚轮应该滚列表，而不是缩放图片。
        if isPointerOverPanel?() == true {
            return false
        }
        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY

        // 触控板横向滑动 → 上一张 / 下一张
        if event.hasPreciseScrollingDeltas,
           abs(deltaX) > abs(deltaY) * 1.6,
           abs(deltaX) > 0.5 {
            swipeAccumulator += deltaX
            let now = Date().timeIntervalSince1970
            if abs(swipeAccumulator) > 110, now - lastSwipeTime > 0.3 {
                onSwipe?(swipeAccumulator > 0)
                lastSwipeTime = now
                swipeAccumulator = 0
            }
            if event.phase == .ended || event.momentumPhase == .ended || event.phase == .cancelled {
                swipeAccumulator = 0
            }
            return true
        }

        // 纵向滚轮 → 缩放
        if abs(deltaY) > 0.01 {
            let sensitivity: CGFloat = event.hasPreciseScrollingDeltas ? 0.004 : 0.12
            onScrollZoom?(deltaY * sensitivity)
            swipeAccumulator = 0
            return true
        }

        return false
    }

    /// 这个事件是不是发给查看器所在窗口的。
    ///
    /// 从大图点进「排版」面板后，查看器还在后面活着，这个监听也还开着 ——
    /// 之前不判断窗口，双指一划就被当成缩放图片整个吃掉（`return true`），
    /// 于是面板里的列表一个滚轮事件都收不到，看起来就是「右边滚不动」。
    /// sheet 是独立窗口，凡是从那儿来的事件一律放行；ESC 也因此能正常关面板而不是关查看器。
    private func isViewerEvent(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return true }
        if window.isSheet { return false }
        guard let viewerWindow else { return true }
        return window === viewerWindow
    }
}
