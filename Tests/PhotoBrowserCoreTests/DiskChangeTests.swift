import XCTest
@testable import PhotoBrowserCore

/// 磁盘变化感知：目录快照 + 增量对账。
final class DiskChangeTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserDiskChangeTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    // MARK: - 工具

    private func write(_ relativePath: String, bytes: Int = 32) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: max(bytes, 1)).write(to: url)
        return url
    }

    // MARK: - 快照

    func testSnapshotListsOnlyMediaFilesInThatDirectory() throws {
        try write("a.jpg")
        try write("b.ARW")
        try write("c.txt")
        try write("sub/d.jpg")

        let items = DirectorySnapshot.items(in: root)

        let names = Set(items.map(\.fileName))
        XCTAssertEqual(names, ["a.jpg", "b.ARW"], "子目录里的文件和不受支持的格式都不该进来")
    }

    func testSnapshotSkipsHiddenFiles() throws {
        try write(".hidden.jpg")
        try write("visible.jpg")

        let items = DirectorySnapshot.items(in: root)
        XCTAssertEqual(items.map(\.fileName), ["visible.jpg"])
    }

    // MARK: - 对账

    func testDiffDetectsAddedFile() throws {
        try write("new.jpg")
        let snapshot = DirectorySnapshot.items(in: root)

        let delta = DirectoryDelta.diff(snapshot: snapshot, existing: [])
        XCTAssertEqual(delta.added.map(\.fileName), ["new.jpg"])
        XCTAssertTrue(delta.removed.isEmpty)
        XCTAssertFalse(delta.isEmpty)
    }

    func testDiffDetectsRemovedFile() throws {
        let url = try write("gone.jpg")
        let before = DirectorySnapshot.items(in: root)
        XCTAssertEqual(before.count, 1)

        try FileManager.default.removeItem(at: url)
        let after = DirectorySnapshot.items(in: root)

        let delta = DirectoryDelta.diff(snapshot: after, existing: before)
        XCTAssertEqual(delta.removed.map(\.fileName), ["gone.jpg"])
        XCTAssertTrue(delta.added.isEmpty)
    }

    func testDiffDetectsModifiedFile() throws {
        let url = try write("changed.jpg", bytes: 32)
        let before = DirectorySnapshot.items(in: root)

        try Data(repeating: 0x42, count: 128).write(to: url)
        let after = DirectorySnapshot.items(in: root)

        let delta = DirectoryDelta.diff(snapshot: after, existing: before)
        XCTAssertEqual(delta.modified.map(\.fileName), ["changed.jpg"])
        XCTAssertTrue(delta.added.isEmpty)
        XCTAssertTrue(delta.removed.isEmpty)
    }

    func testDiffIsEmptyWhenNothingChanged() throws {
        try write("same.jpg")
        let snapshot = DirectorySnapshot.items(in: root)
        let delta = DirectoryDelta.diff(snapshot: snapshot, existing: snapshot)
        XCTAssertTrue(delta.isEmpty)
    }

    // MARK: - 监听器

    func testWatcherStartsAndStops() {
        let watcher = FolderWatcher(paths: [root]) { _ in }
        XCTAssertFalse(watcher.isWatching)
        watcher.start()
        XCTAssertTrue(watcher.isWatching)
        watcher.stop()
        XCTAssertFalse(watcher.isWatching)
    }

    func testWatcherWithNoPathsDoesNothing() {
        let watcher = FolderWatcher(paths: []) { _ in }
        watcher.start()
        XCTAssertFalse(watcher.isWatching)
    }

    func testWatcherReportsChangedFiles() throws {
        // 真跑一次 FSEvents：新建一个文件，监听器应该把它的路径报上来。
        //
        // FSEvents 是内核事件流，合并窗口 1 秒，所以这里要等一会儿。
        // 机器太慢 / 事件被合并掉时可能收不到 —— 那就只当「没验证到」，
        // 不能因为环境问题把整个套件判成失败。
        let received = expectation(description: "收到文件变化")
        let box = ResultBox()

        let watcher = FolderWatcher(paths: [root], latency: 0.2) { paths in
            guard box.take(paths.contains { $0.lastPathComponent == "新文件.jpg" }) else { return }
            received.fulfill()
        }
        watcher.start()
        defer { watcher.stop() }

        try write("新文件.jpg")

        // FSEvents 的 latency 是**上限**不是下限，事件通常几毫秒就到；
        // 给 10 秒足够宽松，真收不到就说明监听坏了 —— 那就该失败。
        let outcome = XCTWaiter().wait(for: [received], timeout: 10)
        XCTAssertEqual(outcome, .completed, "FSEvents 应该把新建的文件报上来")
    }

    /// 一次性的小盒子：把回调（后台线程）里的结果带到测试线程。
    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false

        /// 已经报过一次就不再报第二次（避免重复 fulfill）。
        func take(_ condition: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard condition, !fired else { return false }
            fired = true
            return true
        }
    }
}
