import XCTest
@testable import PhotoBrowserCore

final class TrashServiceTests: XCTestCase {

    private var root: URL!
    private var fakeTrash: URL!

    override func setUpWithError() throws {
        root = try TestSupport.makeTempDirectory()
        fakeTrash = root.appendingPathComponent("_trash", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// 用临时目录冒充废纸篓：验证“移走 + 记录新位置”的契约，不污染真实废纸篓。
    private func makeService() -> TrashService {
        let trash = fakeTrash!
        return TrashService { url in
            var destination = trash.appendingPathComponent(url.lastPathComponent)
            var suffix = 2
            while FileManager.default.fileExists(atPath: destination.path) {
                destination = trash.appendingPathComponent(
                    "\(url.deletingPathExtension().lastPathComponent) \(suffix).\(url.pathExtension)")
                suffix += 1
            }
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }

    private func makeFile(named name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    func testMovesFileOutOfOriginalLocation() throws {
        let file = try makeFile(named: "IMG_1.JPG")
        let results = makeService().moveToTrash(urls: [file])

        XCTAssertEqual(results.count, 1)
        let result = try XCTUnwrap(results.first)
        XCTAssertTrue(result.succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "原位置应该已经空了")

        let trashed = try XCTUnwrap(result.trashedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
        XCTAssertTrue(result.canRestore, "拿得到废纸篓里的位置才能撤销")
    }

    func testRestoresFromTrashedLocation() throws {
        let file = try makeFile(named: "IMG_2.JPG")
        let result = try XCTUnwrap(makeService().moveToTrash(urls: [file]).first)
        let trashed = try XCTUnwrap(result.trashedURL)

        // 撤销就是这个动作：从废纸篓挪回原路径。
        try FileManager.default.moveItem(at: trashed, to: result.originalURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testNameCollisionKeepsBothFiles() throws {
        let first = try makeFile(named: "IMG_3.JPG")
        let service = makeService()
        _ = service.moveToTrash(urls: [first])

        let second = try makeFile(named: "IMG_3.JPG")
        let result = try XCTUnwrap(service.moveToTrash(urls: [second]).first)
        let trashed = try XCTUnwrap(result.trashedURL)

        XCTAssertNotEqual(trashed.lastPathComponent, second.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fakeTrash.path).count, 2)
    }

    func testMissingFileCountsAsRemoved() throws {
        let missing = root.appendingPathComponent("gone.jpg")
        let result = try XCTUnwrap(makeService().moveToTrash(urls: [missing]).first)

        // 文件本来就不在了：列表里不该继续留着它，但没有可恢复的内容。
        XCTAssertTrue(result.succeeded)
        XCTAssertNil(result.trashedURL)
        XCTAssertFalse(result.canRestore)
    }

    func testFailureIsReportedAndDoesNotBlockOthers() throws {
        let good = try makeFile(named: "IMG_4.JPG")
        let bad = root.appendingPathComponent("locked.JPG")
        try Data("x".utf8).write(to: bad)

        let trash = fakeTrash!
        let service = TrashService { url in
            if url.lastPathComponent == "locked.JPG" {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSFileWriteNoPermissionError,
                    userInfo: [NSLocalizedDescriptionKey: "没有权限"])
            }
            var destination = trash.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                destination = trash.appendingPathComponent("dup-" + url.lastPathComponent)
            }
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }

        let results = service.moveToTrash(urls: [good, bad])
        XCTAssertEqual(results.count, 2)

        let succeeded = results.filter(\.succeeded)
        let failed = results.filter { !$0.succeeded }
        XCTAssertEqual(succeeded.count, 1)
        XCTAssertEqual(failed.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: good.path), "一个失败不该影响另一个")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path), "失败的文件应该留在原处")
        XCTAssertNotNil(failed.first?.error)
    }

    /// 走系统 `FileManager.trashItem` 的集成测试：
    /// 这是整个功能的实际路径，顺便验证撤销依赖的 `resultingItemURL` 真的会被填上。
    func testSystemTrashOperationReturnsTrashedURL() throws {
        let file = try makeFile(named: "PhotoBrowserTrashProbe-\(UUID().uuidString).txt")
        let results = TrashService.default.moveToTrash(urls: [file])
        let result = try XCTUnwrap(results.first)

        XCTAssertTrue(result.succeeded, "\(result.error ?? "")")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        let trashed = try XCTUnwrap(result.trashedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))

        // 清理：把探针文件从废纸篓里删掉，不给用户留垃圾。
        try? FileManager.default.removeItem(at: trashed)
    }
}
