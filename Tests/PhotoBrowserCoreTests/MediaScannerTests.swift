import XCTest
@testable import PhotoBrowserCore

final class MediaScannerTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func collect(_ stream: AsyncStream<ScanEvent>) async -> (items: [MediaItem], summary: ScanSummary?, issues: [ScanIssue], failures: [String], folders: [String]) {
        var items: [MediaItem] = []
        var summary: ScanSummary?
        var issues: [ScanIssue] = []
        var failures: [String] = []
        var folders: [String] = []
        for await event in stream {
            switch event {
            case .batch(let batch): items.append(contentsOf: batch)
            case .folders(let paths): folders.append(contentsOf: paths)
            case .issue(let issue): issues.append(issue)
            case .failed(let message): failures.append(message)
            case .finished(let value): summary = value
            }
        }
        return (items, summary, issues, failures, folders)
    }

    /// 侧栏的目录结构靠 `folders` 事件：空文件夹也得报上来。
    func testScanReportsFoldersIncludingEmptyOnes() async throws {
        try TestSupport.writeImage(to: root.appendingPathComponent("a1.png"), width: 50, height: 50)
        let empty = root.appendingPathComponent("空目录", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let nested = empty.appendingPathComponent("再深一层", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let result = await collect(MediaScanner(includeVideos: true).scan(folder: root))

        XCTAssertEqual(Set(result.folders), Set([
            root.path, empty.path, nested.path
        ]))
    }

    func testRecursiveScanFindsSupportedFilesOnly() async throws {
        // 顶层：2 张图片 + 1 个视频 + 1 个不支持文件
        try TestSupport.writeImage(to: root.appendingPathComponent("a1.png"), width: 400, height: 300)
        try TestSupport.writeImage(to: root.appendingPathComponent("a2.jpg"), width: 300, height: 400, type: .jpeg)
        FileManager.default.createFile(atPath: root.appendingPathComponent("note.txt").path, contents: Data("x".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent("clip.mov").path, contents: Data("not-a-real-video".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent(".hidden.jpg").path, contents: Data("x".utf8))

        // 子目录：1 个 RAW 扩展名文件
        let sub = root.appendingPathComponent("Raw", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: sub.appendingPathComponent("b1.arw").path, contents: Data("x".utf8))

        let deeper = sub.appendingPathComponent("Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: deeper, withIntermediateDirectories: true)
        try TestSupport.writeImage(to: deeper.appendingPathComponent("c1.heic"), width: 200, height: 200, type: .heic)

        let scanner = MediaScanner(includeVideos: true, batchSize: 2)
        let result = await collect(scanner.scan(folder: root))

        // a1.png + a2.jpg + clip.mov + Raw/b1.arw + Raw/Nested/c1.heic
        XCTAssertEqual(result.items.count, 5, "应递归找到 5 个受支持的媒体文件")
        XCTAssertEqual(result.summary?.counts.photo, 3)
        XCTAssertEqual(result.summary?.counts.raw, 1)
        XCTAssertEqual(result.summary?.counts.video, 1)
        XCTAssertEqual(result.summary?.counts.total, 5)
        XCTAssertTrue(result.failures.isEmpty)

        let names = result.items.map(\.fileName)
        XCTAssertFalse(names.contains(".hidden.jpg"), "隐藏文件应被跳过")
        XCTAssertFalse(names.contains("note.txt"), "不支持的类型应被跳过")
        // 目录内自然顺序：a1.png 在 a2.jpg 之前
        XCTAssertEqual(names.first, "a1.png")
    }

    func testIncludeVideosFalseSkipsVideos() async throws {
        try TestSupport.writeImage(to: root.appendingPathComponent("a1.png"), width: 100, height: 100)
        FileManager.default.createFile(atPath: root.appendingPathComponent("clip.mp4").path, contents: Data("x".utf8))

        let scanner = MediaScanner(includeVideos: false)
        let result = await collect(scanner.scan(folder: root))

        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.summary?.counts.video, 0)
    }

    func testEmptyFolderReportsZero() async throws {
        let scanner = MediaScanner()
        let result = await collect(scanner.scan(folder: root))
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.summary?.counts.total, 0)
        XCTAssertEqual(result.summary?.counts.stillCount, 0)
    }

    func testMissingFolderReportsFailure() async throws {
        let missing = root.appendingPathComponent("not-here", isDirectory: true)
        let scanner = MediaScanner()
        let result = await collect(scanner.scan(folder: missing))
        XCTAssertFalse(result.failures.isEmpty, "不存在的文件夹应当给出明确失败提示")
    }

    func testBatchSizeRespected() async throws {
        for index in 0..<10 {
            try TestSupport.writeImage(
                to: root.appendingPathComponent("img_\(index).png"), width: 60, height: 60)
        }
        let scanner = MediaScanner(batchSize: 3)

        var batches: [[MediaItem]] = []
        for await event in scanner.scan(folder: root) {
            if case .batch(let batch) = event { batches.append(batch) }
        }
        XCTAssertEqual(batches.count, 4, "10 个文件按 3 个一批应当产出 4 批")
        XCTAssertTrue(batches.dropLast().allSatisfy { $0.count == 3 })
    }
}

/// 排版成品不该被扫成照片。
///
/// 成品落在素材目录外面（`赤柱/PhotoBrowser 导出/`），但那**也在工作区里** ——
/// 不跳过的话，照片墙里会凭空多出一堆不是照片的东西。
final class ExportFolderScanTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testExportFolderIsNotScanned() async throws {
        try TestSupport.writeImage(to: root.appendingPathComponent("真照片.png"), width: 50, height: 50)

        let exportFolder = root.appendingPathComponent(ExportDirectory.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
        try TestSupport.writeImage(to: exportFolder.appendingPathComponent("排版成品.png"), width: 50, height: 50)

        var items: [MediaItem] = []
        for await event in MediaScanner(includeVideos: true).scan(folder: root) {
            if case .batch(let batch) = event { items.append(contentsOf: batch) }
        }

        XCTAssertEqual(items.map(\.fileName), ["真照片.png"])
    }

    func testExportProductsBesideOriginalsAreNotScanned() async throws {
        // 成品现在直接写在选中的目录里，和原图混在一起 —— 两种都得认出来。
        try TestSupport.writeImage(to: root.appendingPathComponent("IMG_3705.JPG"), width: 50, height: 50)
        try TestSupport.writeImage(
            to: root.appendingPathComponent("2026-09-27 143022 横竖混拼.png"),
            width: 50, height: 50)
        try TestSupport.writeImage(
            to: root.appendingPathComponent("2026-09-27 143022 色块 + 单图.jpg"),
            width: 50, height: 50)

        let nested = root.appendingPathComponent("子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try TestSupport.writeImage(to: nested.appendingPathComponent("真照片2.jpg"), width: 50, height: 50)
        try TestSupport.writeImage(
            to: nested.appendingPathComponent("2026-09-27 143023 散落拼贴.jpg"),
            width: 50, height: 50)

        var names: [String] = []
        for await event in MediaScanner(includeVideos: true).scan(folder: root) {
            if case .batch(let batch) = event { names.append(contentsOf: batch.map(\.fileName)) }
        }
        XCTAssertEqual(Set(names), ["IMG_3705.JPG", "真照片2.jpg"])
    }

    func testExportFolderNameMatchesWhatTheExporterUses() {
        // 扫描器跳过的名字必须和导出器建的名字一模一样。
        XCTAssertEqual(ExportDirectory.folderName, "PhotoBrowser 导出")
    }
}
