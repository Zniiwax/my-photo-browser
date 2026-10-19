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

    // MARK: - 特征值不能被当「空记录」删掉

    /// 一张照片可能一个标签都没拿到（纯色图、截图、分类器拿不准的极端特写），
    /// 但特征值算出来了 —— 那也是存量，不能因为「没标签」就把整行删掉。
    func testFeatureKeepsARecordAliveWithoutLabels() throws {
        let feature = Data((0..<32).map { UInt8($0) })
        try catalog.setLabels([], feature: feature, for: "/photos/blank.jpg")

        XCTAssertNotNil(catalog.record(for: "/photos/blank.jpg"), "有特征值的行不该被删")
        XCTAssertEqual(catalog.record(for: "/photos/blank.jpg")?.hasFeature, true)
        XCTAssertEqual(catalog.feature(for: "/photos/blank.jpg"), feature)
        XCTAssertEqual(catalog.count, 1)
    }

    /// 真什么都没有（没标签、没特征值、没评分旗标、也没跑过模型）的行还是要删掉。
    ///
    /// 注意：跑过模型的行**不算空** —— `labelsModelID` 本身就是「已分析」的凭据，
    /// 删了它这张照片下次启动又会重跑一遍。所以这里用「打星又取消」造一条真空白记录。
    func testTrulyBlankRecordIsStillRemoved() throws {
        try catalog.setRating(3, for: ["/photos/nothing.jpg"])
        try catalog.setRating(0, for: ["/photos/nothing.jpg"])
        XCTAssertNil(catalog.record(for: "/photos/nothing.jpg"))
        XCTAssertEqual(catalog.count, 0)
    }

    func testLabelsAndFeatureSurviveTogether() throws {
        let feature = Data(repeating: 7, count: 16)
        try catalog.setLabels(["flower"], feature: feature, for: "/photos/f.jpg")

        let record = try XCTUnwrap(catalog.record(for: "/photos/f.jpg"))
        XCTAssertEqual(record.labels, ["flower"])
        XCTAssertTrue(record.hasFeature)
        XCTAssertEqual(catalog.feature(for: "/photos/f.jpg"), feature)
    }

    /// 之后再改标签（不带特征值）不该把已有的向量抹掉。
    func testUpdatingLabelsKeepsTheExistingFeature() throws {
        try catalog.setLabels([], feature: Data(repeating: 1, count: 16), for: "/photos/x.jpg")
        try catalog.setLabels(["tree"], for: "/photos/x.jpg")

        let record = try XCTUnwrap(catalog.record(for: "/photos/x.jpg"))
        XCTAssertEqual(record.labels, ["tree"])
        XCTAssertTrue(record.hasFeature)
        XCTAssertNotNil(catalog.feature(for: "/photos/x.jpg"))
    }

    /// 把标签清空、但特征值还在时也不能删。
    func testClearingLabelsKeepsTheFeatureRow() throws {
        try catalog.setLabels(["tree"], feature: Data(repeating: 2, count: 16), for: "/photos/y.jpg")
        try catalog.setLabels([], for: "/photos/y.jpg")

        XCTAssertNotNil(catalog.record(for: "/photos/y.jpg"))
        XCTAssertNotNil(catalog.feature(for: "/photos/y.jpg"))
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

    /// 分类跑成功、但一个标签都没过门槛：也算「分析过」，不能每次启动重跑。
    func testPhotoWithNoLabelsStillCountsAsAnalyzed() throws {
        try catalog.setLabels([], for: "/photos/blank.jpg")

        XCTAssertTrue(catalog.pathsAnalyzed().contains("/photos/blank.jpg"),
                      "跑过当前模型就算分析过，哪怕没有标签")
        XCTAssertFalse(catalog.pathsWithLabels().contains("/photos/blank.jpg"),
                       "没标签的不算「可搜索」")
        XCTAssertNotNil(catalog.record(for: "/photos/blank.jpg"),
                        "带模型标记的记录不能被当成空记录删掉 —— 那正是「已分析」的凭据")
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

    // MARK: - 主题计数

    func testThemeCountsComeFromLabels() throws {
        try catalog.setLabels(["flower", "plant"], for: "/photos/a.jpg")
        try catalog.setLabels(["food"], for: "/photos/b.jpg")

        let plant = try XCTUnwrap(PhotoThemeLibrary.theme(id: "plant"))
        let night = try XCTUnwrap(PhotoThemeLibrary.theme(id: "night"))
        XCTAssertEqual(catalog.count(matchingLabels: plant.labels), 1)
        XCTAssertEqual(catalog.count(matchingLabels: night.labels), 0, "没有照片的桶就是 0")
        XCTAssertEqual(catalog.analyzedCount, 2, "两张都拿到了标签")
    }

    /// 主题计数必须和网格筛选用同一套边界规则，否则侧栏说 3 张、点进去 1 张。
    func testThemeCountMatchesTheFilteredGrid() throws {
        try catalog.setLabels(["sunflower"], for: "/photos/a.jpg")
        try catalog.setLabels(["flower"], for: "/photos/b.jpg")

        let plant = try XCTUnwrap(PhotoThemeLibrary.theme(id: "plant"))
        // 「花与植物」里既有 flower 也有 sunflower，所以两张都算。
        XCTAssertEqual(catalog.count(matchingLabels: plant.labels), 2)
        XCTAssertEqual(
            Set(catalog.paths(matchingLabels: plant.labels)),
            ["/photos/a.jpg", "/photos/b.jpg"],
            "侧栏数字和筛选出来的张数必须一致")
    }

    func testEmptyThemeLabelListCountsZero() {
        XCTAssertEqual(catalog.count(matchingLabels: []), 0)
    }

    // MARK: - 特征值的批量读取（相似搜索要用）

    func testFeaturesBulkReadSkipsPhotosWithoutFeature() throws {
        let a: [Float] = [1, 2, 3]
        let b: [Float] = [4, 5, 6]
        try catalog.setLabels(["sky"], feature: encode(a), for: "/photos/a.jpg")
        try catalog.setLabels(["sky"], feature: encode(b), for: "/photos/b.jpg")
        try catalog.setLabels(["sky"], for: "/photos/no-feature.jpg")

        let features = catalog.features(for: ["/photos/a.jpg", "/photos/b.jpg", "/photos/no-feature.jpg"])
        XCTAssertEqual(features.count, 2, "没有特征值的那张不出现在结果里")
        XCTAssertEqual(features["/photos/a.jpg"]?.count, 3)
        XCTAssertEqual(features["/photos/b.jpg"]?[2] ?? 0, 6, accuracy: 0.01)
        XCTAssertNil(features["/photos/no-feature.jpg"])
    }

    func testFeaturesBulkReadHandlesManyPaths() throws {
        // 超过一次绑定上限（400）也要能全部拿到 —— 相似搜索是拿整个库来比的。
        let paths = (0..<1000).map { "/photos/\($0).jpg" }
        for path in paths {
            try catalog.setLabels(["sky"], feature: encode([1, 1]), for: path)
        }
        XCTAssertEqual(catalog.features(for: paths).count, 1000)
    }

    /// 按库里的格式（float16）编码。
    private func encode(_ values: [Float]) -> Data {
        let halves = values.map { Float16($0) }
        return halves.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: - 内容指纹：改名 / 移动后把标注认回来

    func testAdoptMovesTheRecordToTheNewPath() throws {
        // 老路径上有一条带评分 / 旗标 / 标签的记录，还带指纹。
        try catalog.setRating(5, for: ["/old/IMG_1.jpg"])
        try catalog.setFlag(.pick, for: ["/old/IMG_1.jpg"])
        try catalog.setLabels(["sky"], feature: Data(repeating: 1, count: 8), for: "/old/IMG_1.jpg")
        try catalog.storeFingerprint("abc123", for: "/old/IMG_1.jpg")

        // 文件改名了：新路径库里没有，但指纹对得上。
        XCTAssertTrue(try catalog.adopt(path: "/new/IMG_1-renamed.jpg", fingerprint: "abc123"))

        let moved = try XCTUnwrap(catalog.record(for: "/new/IMG_1-renamed.jpg"))
        XCTAssertEqual(moved.rating, 5)
        XCTAssertEqual(moved.flag, .pick)
        XCTAssertEqual(moved.labels, ["sky"])
        XCTAssertTrue(moved.hasFeature, "特征值也要跟着走")
        XCTAssertNil(catalog.record(for: "/old/IMG_1.jpg"), "老记录不该留成孤儿")
        XCTAssertEqual(catalog.count, 1, "是搬，不是复制")
    }

    func testAdoptDoesNothingWhenFingerprintIsUnknown() throws {
        try catalog.setRating(4, for: ["/old/a.jpg"])
        try catalog.storeFingerprint("aaa", for: "/old/a.jpg")
        XCTAssertFalse(try catalog.adopt(path: "/new/b.jpg", fingerprint: "bbb"))
        XCTAssertEqual(catalog.record(for: "/old/a.jpg")?.rating, 4, "认不出来就保持原样")
    }

    /// 新路径已经有记录了就不能搬（那是另一张照片）。
    func testAdoptRefusesWhenNewPathAlreadyExists() throws {
        try catalog.setRating(5, for: ["/old/a.jpg"])
        try catalog.storeFingerprint("aaa", for: "/old/a.jpg")
        try catalog.setRating(2, for: ["/new/b.jpg"])
        XCTAssertFalse(try catalog.adopt(path: "/new/b.jpg", fingerprint: "aaa"))
        XCTAssertEqual(catalog.record(for: "/new/b.jpg")?.rating, 2)
        XCTAssertEqual(catalog.record(for: "/old/a.jpg")?.rating, 5)
    }

    func testMissingFingerprintList() throws {
        try catalog.setRating(3, for: ["/a.jpg"])
        try catalog.setRating(3, for: ["/b.jpg"])
        try catalog.storeFingerprint("xx", for: "/b.jpg")
        XCTAssertEqual(catalog.pathsMissingFingerprint(), ["/a.jpg"])
    }

    /// 版本号比实际结构旧时（恢复备份、被降级过）不能把库打开就搞崩 ——
    /// SQLite 没有 `ADD COLUMN IF NOT EXISTS`，所以要自己查列在不在。
    func testUpgradingFromOlderVersionIsIdempotent() throws {
        try catalog.setRating(3, for: ["/photos/a.jpg"])
        catalog = nil

        let raw = try SQLiteDatabase(url: url)
        raw.userVersion = 3          // 退回 v3，但 fingerprint 列其实已经在

        let reopened = try MediaCatalog(url: url)
        XCTAssertEqual(reopened.record(for: "/photos/a.jpg")?.rating, 3)
        XCTAssertEqual(reopened.pathsMissingFingerprint().count, 1, "老记录没有指纹，等着补")
    }

    func testPruneMissingOnlyTouchesGivenRoots() throws {
        let folder = try TestSupport.makeTempDirectory()
        let alive = folder.appendingPathComponent("alive.jpg")
        try TestSupport.writeImage(to: alive, width: 40, height: 40)

        let deadPath = folder.appendingPathComponent("dead.jpg").path
        let alivePath = MediaPath.canonical(alive).path
        try catalog.setRating(4, for: [deadPath, alivePath])

        // 只清这个根底下的：不在根里的记录不该被动。
        try catalog.setRating(5, for: ["/elsewhere/other.jpg"])
        let pruned = catalog.pruneMissingPaths(under: [folder.path])

        XCTAssertEqual(pruned, 1, "只清掉文件确实不在的那条")
        XCTAssertNil(catalog.record(for: deadPath))
        XCTAssertNotNil(catalog.record(for: alivePath), "文件还在的记录不能动")
        XCTAssertNotNil(catalog.record(for: "/elsewhere/other.jpg"), "不在根底下的不动")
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
