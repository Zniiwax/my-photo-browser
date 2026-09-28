import XCTest
import Vision
@testable import PhotoBrowserCore

final class SearchQueryTests: XCTestCase {

    func testChineseWordMapsToLabels() {
        XCTAssertEqual(SearchQuery.labels(for: "日落"), ["sunset_sunrise"])
        XCTAssertTrue(SearchQuery.labels(for: "花").contains("flower"))
        XCTAssertTrue(SearchQuery.labels(for: "月亮").contains("moon"))
        XCTAssertTrue(SearchQuery.labels(for: "人").contains("people"))
    }

    func testEnglishAndUnknownWordsPassThrough() {
        // 英文标签名直接当标签用（词表本身就是英文）
        XCTAssertEqual(SearchQuery.labels(for: "Flower"), ["flower"])
        XCTAssertEqual(SearchQuery.labels(for: "sunset_sunrise"), ["sunset_sunrise"])
        // 没映射过的中文当标签名，命不中就是空结果（不会误匹配）
        XCTAssertEqual(SearchQuery.labels(for: "随便打的"), ["随便打的"])
    }

    func testMultipleWords() {
        let labels = SearchQuery.labels(for: "日落 花")
        XCTAssertTrue(labels.contains("sunset_sunrise"))
        XCTAssertTrue(labels.contains("flower"))
    }

    func testEmptyQuery() {
        XCTAssertTrue(SearchQuery.labels(for: "   ").isEmpty)
        XCTAssertFalse(SearchQuery.isMapped("   "))
    }

    /// 映射目标必须是 Vision 词表里真实存在的名字。
    ///
    /// 这条测试是给「我以为它叫 sunset，其实叫 sunset_sunrise」这类错误兜底的 ——
    /// 写错一个词，搜索就会静默地永远搜不到东西。
    func testAliasTargetsExistInVisionTaxonomy() throws {
        let known = (try? VNClassifyImageRequest().supportedIdentifiers()) ?? []
        guard !known.isEmpty else {
            throw XCTSkip("这台机器取不到 Vision 词表，跳过")
        }
        let taxonomy = Set(known)
        var missing: [String] = []
        for (word, labels) in SearchQuery.aliasTable {
            for label in labels where !taxonomy.contains(label) {
                missing.append("\(word) → \(label)")
            }
        }
        XCTAssertTrue(missing.isEmpty, "这些映射目标不在词表里：\(missing.joined(separator: "、"))")
    }
}

final class PhotoClassifierTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 离线分类跑通：给一张图，拿到标签和 768 维特征值。
    func testClassifyProducesLabelsAndFeature() throws {
        let url = folder.appendingPathComponent("probe.png")
        try TestSupport.writeImage(to: url, width: 512, height: 384)

        let result = try XCTUnwrap(PhotoClassifier.classify(url: url), "分类器没返回结果")
        // 合成图没有真实内容，标签可能很少甚至为空 —— 但特征值必须有，而且维度要固定。
        if let feature = result.feature {
            let values = PhotoClassifier.decodeFeature(feature)
            XCTAssertEqual(values.count, 768, "特征值维度应当是 768")
        } else {
            XCTFail("没拿到特征值")
        }
        XCTAssertLessThanOrEqual(result.labels.count, PhotoClassifier.maxLabels)
    }
}
