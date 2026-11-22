import Foundation
import CoreServices

/// 目录监听器：用 FSEvents 盯着几个根文件夹，磁盘上有变化就报一声。
///
/// ## 为什么是 FSEvents
///
/// 需求是「底层文件变化了，程序能及时感知」，可选方案有三种：
///
/// 1. **定时轮询**（每隔几秒数一遍目录）—— 最简单，但十万张的库每轮都要读一遍目录，
///    白白吃掉 CPU 和电池，而且**感知有延迟**。
/// 2. **`DispatchSource` 目录 fd** —— 只认单个目录自己有没有被改（创建/删除条目），
///    不递归，而且拿不到「改的是哪个文件」。
/// 3. **FSEvents** —— 系统内核级的文件事件流，递归、几乎零 CPU（没变化时不消耗任何东西），
///    还能给出**具体是哪个文件**变了。这正是我们要的。
///
/// 所以选 FSEvents，并且把延迟（latency）设成 1 秒：一次「拷贝进来 200 张照片」
/// 会在一秒内触发几百个事件，合并成一次回调，比逐个处理省得多。
///
/// ## 它只报「哪儿变了」
///
/// 回调给的是**变化发生的路径**（文件或目录）。具体变了什么、该做什么，
/// 由调用方去对账（`DirectorySnapshot`）—— 监听器只管「哪儿变了」，不猜「变了什么」。
public final class FolderWatcher: @unchecked Sendable {

    /// 变化回调：参数是「发生了变化」的路径列表（已去重，可能是文件也可能是目录）。
    public typealias ChangeHandler = @Sendable ([URL]) -> Void

    private var stream: FSEventStreamRef?
    private let handler: ChangeHandler
    private let queue: DispatchQueue
    private let paths: [URL]
    private let latency: CFTimeInterval

    /// - Parameters:
    ///   - paths: 要盯的目录（通常是工作区的根）。
    ///   - latency: 事件合并窗口（秒）。一秒内的成百上千个事件会合并成一次回调。
    ///   - handler: 回调。在后台队列上触发，调用方要自己切到主线程。
    public init(
        paths: [URL],
        latency: CFTimeInterval = 1.0,
        handler: @escaping ChangeHandler
    ) {
        self.paths = paths
        self.latency = latency
        self.handler = handler
        self.queue = DispatchQueue(label: "PhotoBrowser.FolderWatcher", qos: .utility)
    }

    deinit {
        stop()
    }

    /// 开始监听。已经开着就直接返回（换路径请先 `stop()`）。
    public func start() {
        guard stream == nil, !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        // `UseCFTypes`：路径以 CFArray 的形式给出（省得自己解 C 字符串）。
        // `FileEvents`：要文件级事件 —— 否则只知道「哪个目录变了」，对账时得整个目录重扫。
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )

        let watched = paths.map(\.path) as CFArray
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.eventCallback,
            &context,
            watched,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
    }

    /// 停止监听。停了之后可以再 `start()`（路径不变的话）。
    public func stop() {
        guard let current = stream else { return }
        FSEventStreamStop(current)
        FSEventStreamInvalidate(current)
        FSEventStreamRelease(current)
        stream = nil
    }

    /// 当前是否在监听。
    public var isWatching: Bool { stream != nil }

    // MARK: - 事件处理

    /// FSEvents 的 C 回调。必须是 `@convention(c)`，所以它拿不到 `self` ——
    /// 靠 `context.info` 里塞的 `Unmanaged` 指针拿回来。
    private static let eventCallback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
        watcher.handle(eventPaths: eventPaths, count: count)
    }

    /// 把 FSEvents 给的路径整理成一份去重的清单。
    private func handle(eventPaths: UnsafeMutableRawPointer, count: Int) {
        guard count > 0 else { return }
        // `UseCFTypes` 时这里是一个 CFArray，里面是 CFString。
        let array = unsafeBitCast(eventPaths, to: CFArray.self)
        let rawPaths = array as? [String] ?? []

        var changed: Set<URL> = []
        for path in rawPaths {
            guard !path.isEmpty else { continue }
            changed.insert(URL(fileURLWithPath: path))
        }

        guard !changed.isEmpty else { return }
        handler(changed.sorted { $0.path < $1.path })
    }
}
