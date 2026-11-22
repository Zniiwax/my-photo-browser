import XCTest
@testable import PhotoBrowserCore

/// 同组文件（HIF ↔ RAW 跨目录配对）与「孤儿 RAW」的判定。
final class CompanionIndexTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserCompanionTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    // MARK: - 工具

    private func item(_ relativePath: String, kind: MediaKind) -> MediaItem {
        MediaItem(
            url: root.appendingPathComponent(relativePath),
            kind: kind,
            fileSize: 1024)
    }

    // MARK: - 跨目录配对

    func testPairsHIFAndRAWAcrossSiblingDirectories() {
        let hif = item("赤柱/HIF/DSC02800.HIF", kind: .photo)
        let raw = item("赤柱/RAW/DSC02800.ARW", kind: .raw)

        let index = CompanionIndex(items: [hif, raw])

        let companions = index.companions(of: hif)
        XCTAssertEqual(companions.count, 1)
        XCTAssertEqual(companions.first?.item.id, raw.id)
        XCTAssertEqual(companions.first?.relation, .raw)

        let back = index.companions(of: raw)
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back.first?.relation, .compressed)
    }

    func testDoesNotPairFilesInUnrelatedDirectories() {
        // 同名，但两个目录连父目录都不一样 —— 不能当成同组。
        let a = item("这边/别处/DSC02800.ARW", kind: .raw)
        let b = item("那边/另一个地方/DSC02800.HIF", kind: .photo)

        let index = CompanionIndex(items: [a, b])
        XCTAssertTrue(index.companions(of: a).isEmpty)
        XCTAssertTrue(index.companions(of: b).isEmpty)
    }

    func testPairsByDirectoryNameWhenNoSharedFileNameRemains() {
        // HIF 全被删光：那个目录还在，但一个文件都不剩（所以要靠「已知目录」告诉索引）。
        // 光靠文件名认不出这俩是一对，孤儿 RAW 就全漏掉了。
        let raw = item("赤柱/RAW/DSC02784.ARW", kind: .raw)
        let emptyHIF = root.appendingPathComponent("赤柱/HIF", isDirectory: true).path

        let index = CompanionIndex(items: [raw], directories: [emptyHIF])
        XCTAssertEqual(index.orphanRaws.map(\.fileName), ["DSC02784.ARW"])
    }

    func testDoesNotPairRawDirectoryWithJpegDirectoryByName() {
        // `RAW/`（原片）旁边放 `JPG/`（导出的成片）是很常见的存法：
        // 这时 RAW 原片是有用的，不能因为目录里没有同名文件就当成孤儿。
        let raw = item("赤柱/RAW/DSC02800.ARW", kind: .raw)
        let jpeg = item("赤柱/JPG/DSC09999.JPG", kind: .photo)

        let index = CompanionIndex(items: [raw, jpeg])
        XCTAssertTrue(index.orphanRaws.isEmpty)
        XCTAssertTrue(index.orphanCompressedRaws.isEmpty)
    }

    func testDoesNotPairSameDirectoryFiles() {
        // 同目录的 RAW / JPEG 由 MediaPairing 管，不算「同组文件」。
        let raw = item("赤柱/RAW/DSC02800.ARW", kind: .raw)
        let jpeg = item("赤柱/RAW/DSC02800.JPG", kind: .photo)

        let index = CompanionIndex(items: [raw, jpeg])
        XCTAssertTrue(index.companions(of: raw).isEmpty)
    }

    func testIgnoresVideos() {
        let video = item("赤柱/视频/VID_0001.MOV", kind: .video)
        let raw = item("赤柱/RAW/DSC02800.ARW", kind: .raw)
        let index = CompanionIndex(items: [video, raw])
        XCTAssertTrue(index.companions(of: video).isEmpty)
    }

    // MARK: - 孤儿 RAW

    func testDetectsOrphanRawWhenCompressedPartnerIsGone() {
        // HIF 那张被用户挑片时删掉了，RAW 就留下了。
        let raw = item("赤柱/RAW/DSC02784.ARW", kind: .raw)
        let other = item("赤柱/HIF/DSC02700.HIF", kind: .photo)

        let index = CompanionIndex(items: [raw, other])

        XCTAssertEqual(index.orphanRaws.map(\.fileName), ["DSC02784.ARW"])
        // 反过来看：DSC02700.HIF 的 RAW 那一半也不在，它同样是孤儿压缩 RAW。
        XCTAssertEqual(index.orphanCompressedRaws.map(\.fileName), ["DSC02700.HIF"])
    }

    func testDoesNotReportOrphansInRawOnlyLibrary() {
        // 只有 RAW、从没存过压缩 RAW 的素材库 —— 一个孤儿都不该有。
        let items = (0..<3).map { item("只有RAW/DSC000\($0).ARW", kind: .raw) }
        let index = CompanionIndex(items: items)
        XCTAssertTrue(index.orphanRaws.isEmpty)
    }

    func testDoesNotReportOrphanWhenBothSidesExist() {
        let raw = item("赤柱/RAW/DSC02800.ARW", kind: .raw)
        let hif = item("赤柱/HIF/DSC02800.HIF", kind: .photo)
        let index = CompanionIndex(items: [raw, hif])
        XCTAssertTrue(index.orphanRaws.isEmpty)
        XCTAssertTrue(index.orphanCompressedRaws.isEmpty)
    }

    func testDetectsOrphanCompressedRawWhenRawIsGone() {
        let hif = item("赤柱/HIF/DSC02794.HIF", kind: .photo)
        let other = item("赤柱/RAW/DSC02700.ARW", kind: .raw)

        let index = CompanionIndex(items: [hif, other])
        XCTAssertEqual(index.orphanCompressedRaws.map(\.fileName), ["DSC02794.HIF"])
        // 同一批里，DSC02700.ARW 的压缩那一半也不在。
        XCTAssertEqual(index.orphanRaws.map(\.fileName), ["DSC02700.ARW"])
    }

    func testStemIgnoresCaseAndExtension() {
        let lower = item("赤柱/HIF/dsc02800.hif", kind: .photo)
        let upper = item("赤柱/RAW/DSC02800.ARW", kind: .raw)
        XCTAssertEqual(CompanionIndex.stem(for: lower), CompanionIndex.stem(for: upper))
    }
}
