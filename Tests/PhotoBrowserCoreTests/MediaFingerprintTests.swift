import XCTest
@testable import PhotoBrowserCore

/// 指纹是用来"把标注认回来"的，所以两条性质最要紧：
/// **同一个文件每次算出来一样**，**不同文件算出来不一样**。
final class MediaFingerprintTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, bytes: Int, seed: UInt8) throws -> URL {
        let data = Data((0..<bytes).map { UInt8(($0 &* 31 &+ Int(seed)) % 251) })
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testSameFileSameFingerprint() throws {
        let url = try write("a.bin", bytes: 400_000, seed: 1)
        XCTAssertEqual(MediaFingerprint.compute(for: url), MediaFingerprint.compute(for: url))
    }

    func testDifferentFilesDifferentFingerprints() throws {
        let a = try write("a.bin", bytes: 400_000, seed: 1)
        let b = try write("b.bin", bytes: 400_000, seed: 2)
        XCTAssertNotEqual(MediaFingerprint.compute(for: a), MediaFingerprint.compute(for: b))
    }

    /// 改个名字不影响指纹 —— 这正是它的用途。
    func testRenameKeepsFingerprint() throws {
        let url = try write("before.bin", bytes: 300_000, seed: 3)
        let before = MediaFingerprint.compute(for: url)
        let renamed = folder.appendingPathComponent("after.bin")
        try FileManager.default.moveItem(at: url, to: renamed)
        XCTAssertEqual(MediaFingerprint.compute(for: renamed), before)
    }

    /// 尾巴变了也要算不同（只嗅头的实现会在这里翻车）。
    func testTailChangeIsDetected() throws {
        let url = try write("tail.bin", bytes: 400_000, seed: 4)
        let before = MediaFingerprint.compute(for: url)
        var data = try Data(contentsOf: url)
        data[data.count - 10] = data[data.count - 10] &+ 1
        try data.write(to: url)
        XCTAssertNotEqual(MediaFingerprint.compute(for: url), before)
    }

    func testShortFileAlsoWorks() throws {
        let url = try write("small.bin", bytes: 100, seed: 5)
        XCTAssertNotNil(MediaFingerprint.compute(for: url))
    }

    func testMissingFileReturnsNil() {
        // 算不出来就返回 nil —— 调用方退回按路径记账，而不是把记录删了。
        XCTAssertNil(MediaFingerprint.compute(for: folder.appendingPathComponent("nope.bin")))
    }
}
