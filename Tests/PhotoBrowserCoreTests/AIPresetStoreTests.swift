import XCTest
@testable import PhotoBrowserCore

/// 自建玩法存在索引库里。这里盯三件事：存了能读回来、改是同一条而不是又存一份、
/// 以及 schema 从 v2 升到 v3 时不动照片那一份账。
final class AIPresetStoreTests: XCTestCase {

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

    func testStartsEmpty() {
        XCTAssertTrue(catalog.aiPresets().isEmpty)
    }

    func testSaveAndReadBack() throws {
        let saved = try catalog.saveAIPreset(name: "去游客", prompt: "把背景里的路人去掉")

        XCTAssertTrue(saved.id.hasPrefix("user-"), "自建玩法的 id 要带前缀，撞不上内置的")
        XCTAssertEqual(saved.source, .user)
        XCTAssertEqual(saved.group, .mine)
        XCTAssertEqual(saved.compare, .auto, "自己写的提示词，改不改构图看不出来")

        let stored = catalog.aiPresets()
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.name, "去游客")
        XCTAssertEqual(stored.first?.prompt, "把背景里的路人去掉")
        XCTAssertEqual(stored.first?.source, .user)
    }

    func testSummaryComesFromThePrompt() throws {
        try catalog.saveAIPreset(name: "长提示词", prompt: "第一行\n第二行")
        XCTAssertEqual(catalog.aiPresets().first?.summary, "第一行")
    }

    func testSavingTheSameIDUpdatesInsteadOfAppending() throws {
        let first = try catalog.saveAIPreset(name: "A", prompt: "a")
        try catalog.saveAIPreset(name: "B", prompt: "b")
        try catalog.saveAIPreset(id: first.id, name: "A 改过", prompt: "a2")

        let stored = catalog.aiPresets()
        XCTAssertEqual(stored.count, 2, "同一个 id 再存一次是覆盖，不是新增")
        XCTAssertEqual(stored.map(\.name), ["A 改过", "B"], "先存的还在前面，改名字不该让列表重排")
        XCTAssertEqual(stored.first?.prompt, "a2")
    }

    func testDelete() throws {
        let saved = try catalog.saveAIPreset(name: "临时", prompt: "x")
        try catalog.deleteAIPreset(id: saved.id)
        XCTAssertTrue(catalog.aiPresets().isEmpty)
    }

    func testEmptyNameOrPromptIsRejected() {
        XCTAssertThrowsError(try catalog.saveAIPreset(name: "   ", prompt: "x"))
        XCTAssertThrowsError(try catalog.saveAIPreset(name: "x", prompt: "  \n "))
    }

    func testPresetsAndPhotoRecordsLiveSideBySide() throws {
        // 同一个库、两张表，互不干扰：存玩法不该动照片的评分。
        try catalog.setRating(5, for: ["/photos/a.jpg"])
        try catalog.saveAIPreset(name: "玩法", prompt: "x")

        XCTAssertEqual(catalog.count, 1, "照片记录还是 1 条")
        XCTAssertEqual(catalog.record(for: "/photos/a.jpg")?.rating, 5)
        XCTAssertEqual(catalog.aiPresets().count, 1)
    }

    /// 老库（v2）里没有 `ai_preset` 表，升上来只该多一张表。
    func testUpgradingAnOlderDatabaseOnlyAddsTheTable() throws {
        try catalog.setRating(4, for: ["/photos/a.jpg"])
        try catalog.setFlag(.pick, for: ["/photos/a.jpg"])
        catalog = nil

        // 把它退回 v2 的样子。
        let raw = try SQLiteDatabase(url: url)
        try raw.execute("DROP TABLE IF EXISTS ai_preset;")
        raw.userVersion = 2

        let reopened = try MediaCatalog(url: url)
        let record = reopened.record(for: "/photos/a.jpg")
        XCTAssertEqual(record?.rating, 4, "升级不该动照片那一份账")
        XCTAssertEqual(record?.flag, .pick)
        XCTAssertTrue(reopened.aiPresets().isEmpty, "表是新加的，本来就该是空的")

        try reopened.saveAIPreset(name: "新的", prompt: "y")
        XCTAssertEqual(reopened.aiPresets().count, 1, "升完还能正常写")
    }
}
