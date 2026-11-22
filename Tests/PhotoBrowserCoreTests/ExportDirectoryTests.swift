import XCTest
@testable import PhotoBrowserCore

/// 导出目录的位置规则。
///
/// 用户的要求：素材在 `赤柱/HIF/` 里排版导出，成品应该落在 `赤柱/` 下面新建的文件夹，
/// 而不是丢进 `HIF/` 里（会被 App 自己扫成一堆"照片"），也不是丢进「下载」里找不到。
final class ExportDirectoryTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserExportTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    /// 建一个真实存在的目录（规则要求父目录存在才能建导出文件夹）。
    private func makeDirectory(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testExportsBesideTheProcessedFolderNotInsideIt() throws {
        // 素材在 赤柱/HIF/ → 成品落在 赤柱/PhotoBrowser 导出/
        let hif = try makeDirectory("赤柱/HIF")
        let materials = [hif.appendingPathComponent("DSC0001.HIF")]

        let directory = ExportDirectory.suggested(for: materials)
        XCTAssertEqual(
            directory.path,
            root.appendingPathComponent("赤柱/PhotoBrowser 导出", isDirectory: true).path)
    }

    func testUsesCommonParentWhenMaterialsSpanFolders() throws {
        // HIF 和 RAW 各一份 → 共同父目录是 赤柱
        let hif = try makeDirectory("赤柱/HIF")
        let raw = try makeDirectory("赤柱/RAW")
        let materials = [
            hif.appendingPathComponent("DSC0001.HIF"),
            raw.appendingPathComponent("DSC0001.ARW"),
        ]

        let directory = ExportDirectory.suggested(for: materials)
        XCTAssertEqual(
            directory.path,
            root.appendingPathComponent("赤柱/PhotoBrowser 导出", isDirectory: true).path)
    }

    func testCommonAncestorOfSiblingPaths() {
        XCTAssertEqual(
            ExportDirectory.commonAncestor(of: ["/a/b/c", "/a/b/d"]),
            "/a/b")
        XCTAssertEqual(
            ExportDirectory.commonAncestor(of: ["/a/b/c", "/a/b/d/e"]),
            "/a/b")
        XCTAssertEqual(
            ExportDirectory.commonAncestor(of: ["/a/b"]),
            "/a/b")
    }

    func testCommonAncestorOfUnrelatedPathsIsRoot() {
        XCTAssertEqual(
            ExportDirectory.commonAncestor(of: ["/a/b", "/c/d"]),
            "/")
    }

    func testIsAncestor() {
        XCTAssertTrue(ExportDirectory.isAncestor("/a/b", of: "/a/b/c"))
        XCTAssertTrue(ExportDirectory.isAncestor("/a/b", of: "/a/b"))
        XCTAssertFalse(ExportDirectory.isAncestor("/a/b", of: "/a/bc"))
        XCTAssertTrue(ExportDirectory.isAncestor("/", of: "/anything"))
    }

    func testFallsBackWhenThereAreNoMaterials() {
        let directory = ExportDirectory.suggested(for: [])
        XCTAssertEqual(directory.lastPathComponent, ExportDirectory.folderName)
    }

    func testScatteredMaterialsStillLandInTheirCommonParent() throws {
        // 素材散在两个平级目录里 → 共同父目录（这里就是临时根）下建文件夹。
        let a = try makeDirectory("甲/x")
        let b = try makeDirectory("乙/y")
        let materials = [
            a.appendingPathComponent("1.jpg"),
            b.appendingPathComponent("2.jpg"),
        ]

        let directory = ExportDirectory.suggested(for: materials)
        XCTAssertEqual(
            directory.path,
            root.appendingPathComponent("PhotoBrowser 导出", isDirectory: true).path)
    }

    func testTooShallowFoldersAreRejectedAsExportLocation() {
        // 这些位置散得太开时会被退到 —— 在那儿建文件夹既没意义又容易混进别的东西。
        XCTAssertFalse(ExportDirectory.isSensible("/"))
        XCTAssertFalse(ExportDirectory.isSensible("/Volumes"))
        XCTAssertFalse(ExportDirectory.isSensible("/Users"))
        XCTAssertFalse(ExportDirectory.isSensible(NSHomeDirectory()))
        XCTAssertFalse(ExportDirectory.isSensible("/usr"))
    }

    func testExportFolderNameIsStable() {
        // 扫描器靠这个名字跳过导出目录 —— 改了名字两边就脱节了。
        XCTAssertEqual(ExportDirectory.folderName, "PhotoBrowser 导出")
    }
}
