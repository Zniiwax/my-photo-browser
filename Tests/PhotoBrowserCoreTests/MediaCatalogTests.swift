import XCTest
@testable import PhotoBrowserCore

final class MediaCatalogTests: XCTestCase {

    private var url: URL!
    private var catalog: MediaCatalog!

    override func setUpWithError() throws {
        url = try TestSupport.makeTempDirectory().appendingPathComponent("catalog.sqlite")
        catalog = try MediaCatalog(url: url)
    }

    override func tearDownWithError() throws {
        catalog = nil
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func testEmptyByDefault() {
        XCTAssertEqual(catalog.count, 0)
        XCTAssertNil(catalog.record(for: "/photos/a.jpg"))
    }

    func testRatingAndFlagRoundTrip() throws {
        try catalog.setRating(4, for: ["/photos/a.jpg"])
        try catalog.setFlag(.pick, for: ["/photos/a.jpg"])

        let record = try XCTUnwrap(catalog.record(for: "/photos/a.jpg"))
        XCTAssertEqual(record.rating, 4)
        XCTAssertEqual(record.flag, .pick)
        XCTAssertFalse(record.isEmpty)
    }

    /// 0 星 + 无旗标 + 无标签 = 空记录，不该留在库里。
    func testClearingEverythingRemovesRow() throws {
        try catalog.setRating(3, for: ["/photos/a.jpg"])
        XCTAssertEqual(catalog.count, 1)

        try catalog.setRating(0, for: ["/photos/a.jpg"])
        XCTAssertEqual(catalog.count, 0)
        XCTAssertNil(catalog.record(for: "/photos/a.jpg"))
    }

    func testRatingIsClamped() throws {
        try catalog.setRating(9, for: ["/photos/a.jpg"])
        XCTAssertEqual(catalog.record(for: "/photos/a.jpg")?.rating, 5)

        // 负数按 0 处理。注意 0 星 + 无旗标 + 无标签 = 空记录，会被删掉 ——
        // 所以这里先打上旗标，才能观察「钳到 0」这件事本身。
        try catalog.setFlag(.pick, for: ["/photos/a.jpg"])
        try catalog.setRating(-2, for: ["/photos/a.jpg"])
        let record = try XCTUnwrap(catalog.record(for: "/photos/a.jpg"))
        XCTAssertEqual(record.rating, 0)
        XCTAssertEqual(record.flag, .pick)
    }

    /// 改一张不该动到别的行（JSON 整文件重写最容易在这里出错）。
    func testUpdateOnlyTouchesTargetRow() throws {
        let paths = (0..<5).map { "/photos/\($0).jpg" }
        try catalog.setRating(2, for: paths)
        try catalog.setRating(5, for: [paths[2]])

        let records = catalog.records(for: paths)
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(records[paths[2]]?.rating, 5)
        XCTAssertEqual(records[paths[0]]?.rating, 2)
        XCTAssertEqual(records[paths[4]]?.rating, 2)
    }

    func testBatchRecordsIgnoresUnknownPaths() throws {
        try catalog.setRating(3, for: ["/photos/a.jpg"])
        let records = catalog.records(for: ["/photos/a.jpg", "/photos/missing.jpg"])
        XCTAssertEqual(records.count, 1)
        XCTAssertNotNil(records["/photos/a.jpg"])
    }

    func testLabelsAndModelID() throws {
        try catalog.setLabels(["sky", "mountain", "cloudy"], for: "/photos/a.jpg")
        let record = try XCTUnwrap(catalog.record(for: "/photos/a.jpg"))
        XCTAssertEqual(record.labels, ["sky", "mountain", "cloudy"])
        XCTAssertEqual(record.labelsModelID, MediaCatalog.currentModelID)
    }

    /// 「已分析」的判定必须跟着模型版本走（换模型后要能挑出来重算）。
    func testPathsAnalyzedFollowsModelVersion() throws {
        try catalog.setLabels(["sky"], modelID: "old-model", for: "/photos/a.jpg")
        try catalog.setLabels(["flower"], modelID: MediaCatalog.currentModelID, for: "/photos/b.jpg")

        XCTAssertEqual(catalog.pathsAnalyzed(), ["/photos/b.jpg"])
        XCTAssertEqual(catalog.pathsAnalyzed(modelID: "old-model"), ["/photos/a.jpg"])
        // 只打过星级的照片不算「已分析」——它还没有标签，下次要进队列
        try catalog.setRating(3, for: ["/photos/c.jpg"])
        XCTAssertFalse(catalog.pathsAnalyzed().contains("/photos/c.jpg"))
    }

    func testFilterByRatingAndFlag() throws {
        try catalog.setRating(5, for: ["/photos/a.jpg"])
        try catalog.setRating(2, for: ["/photos/b.jpg"])
        try catalog.setRating(4, for: ["/photos/c.jpg"])
        try catalog.setFlag(.pick, for: ["/photos/a.jpg"])
        try catalog.setFlag(.reject, for: ["/photos/b.jpg"])

        XCTAssertEqual(
            Set(catalog.matchingPaths(CatalogFilter(minimumRating: 4))),
            ["/photos/a.jpg", "/photos/c.jpg"])
        XCTAssertEqual(
            catalog.matchingPaths(CatalogFilter(flag: .pick)), ["/photos/a.jpg"])
        // 默认不排除淘汰，显式要求时才排掉
        XCTAssertEqual(
            Set(catalog.matchingPaths(CatalogFilter(includeRejected: false))),
            ["/photos/a.jpg", "/photos/c.jpg"])
    }

    /// 标签匹配要按逗号边界，不能让 "sun" 命中 "sunflower"。
    func testFilterByLabelsUsesBoundaries() throws {
        try catalog.setLabels(["sunflower", "sky"], for: "/photos/a.jpg")
        try catalog.setLabels(["sunset_sunrise"], for: "/photos/b.jpg")

        XCTAssertEqual(catalog.matchingPaths(CatalogFilter(labels: ["sunset_sunrise"])), ["/photos/b.jpg"])
        XCTAssertTrue(catalog.matchingPaths(CatalogFilter(labels: ["sun"])).isEmpty)
        XCTAssertEqual(catalog.matchingPaths(CatalogFilter(labels: ["sunflower"])), ["/photos/a.jpg"])
        // 多个标签要全部命中
        XCTAssertEqual(
            catalog.matchingPaths(CatalogFilter(labels: ["sunflower", "sky"])), ["/photos/a.jpg"])
    }

    func testRemoveDropsRows() throws {
        try catalog.setLabels(["sky"], for: "/photos/a.jpg")
        try catalog.setLabels(["sky"], for: "/photos/b.jpg")
        try catalog.remove(paths: ["/photos/a.jpg"])
        XCTAssertEqual(catalog.count, 1)
        XCTAssertNil(catalog.record(for: "/photos/a.jpg"))
    }

    /// 重开一次要能读回原样（库落在磁盘上，不是内存）。
    func testPersistsAcrossReopen() throws {
        try catalog.setRating(5, for: ["/photos/a.jpg"])
        try catalog.setLabels(["moon", "night_sky"], for: "/photos/a.jpg")
        catalog = nil

        let reopened = try MediaCatalog(url: url)
        let record = try XCTUnwrap(reopened.record(for: "/photos/a.jpg"))
        XCTAssertEqual(record.rating, 5)
        XCTAssertEqual(record.labels, ["moon", "night_sky"])
    }

    /// 批量写入要在一个事务里，否则几万条会慢到不能用。
    func testBulkWriteIsFast() throws {
        let paths = (0..<5000).map { "/photos/\($0).jpg" }
        let started = Date()
        try catalog.setRating(3, for: paths)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(catalog.count, 5000)
        XCTAssertLessThan(elapsed, 20, "5000 条写入花了 \(elapsed) s，太慢了")
    }
}
