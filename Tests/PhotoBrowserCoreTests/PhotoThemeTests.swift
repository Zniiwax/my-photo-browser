import XCTest
import Vision
@testable import PhotoBrowserCore

/// 主题桶只是"一组标签"，所以最容易出的错不是崩溃，而是**桶永远是空的**：
/// 标签拼错一个字母、或者用了一个词表里根本没有的名字，界面上看起来一切正常，
/// 只是那个桶count 恒为 0。这些测试就是盯着这件事。
final class PhotoThemeTests: XCTestCase {

    func testLibraryHasDistinctThemesWithLabels() {
        let all = PhotoThemeLibrary.all
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "主题 id 不能重复")
        XCTAssertEqual(Set(all.map(\.title)).count, all.count, "主题名字不能重复")
        for theme in all {
            XCTAssertFalse(theme.labels.isEmpty, "\(theme.id)：桶不能是空的")
            XCTAssertFalse(theme.symbol.isEmpty, "\(theme.id)：侧栏要有个图标")
        }
    }

    /// 每个标签都必须是 Vision 词表里真实存在的名字。
    func testEveryLabelExistsInVisionVocabulary() throws {
        let known = Set((try? VNClassifyImageRequest().supportedIdentifiers()) ?? [])
        guard !known.isEmpty else { throw XCTSkip("这台机器取不到 Vision 词表，跳过") }

        var missing: [String] = []
        for theme in PhotoThemeLibrary.all {
            for label in theme.labels where !known.contains(label) {
                missing.append("\(theme.id): \(label)")
            }
        }
        XCTAssertTrue(
            missing.isEmpty,
            "这些标签不在 Vision 词表里（对应的桶会永远空着）：\(missing.joined(separator: "、"))")
    }

    /// 同一个标签不该出现在两个桶里 —— 那会让两行的数字永远一样，等于白列一行。
    /// （如果哪天真的想共享，比如「海边」同时属于风光和水景，把这条改掉并写明理由。）
    func testThemesDoNotShareLabels() {
        var owner: [String: String] = [:]
        var duplicates: [String] = []
        for theme in PhotoThemeLibrary.all {
            for label in theme.labels {
                if let first = owner[label] {
                    duplicates.append("\(label)（\(first) 与 \(theme.id)）")
                } else {
                    owner[label] = theme.id
                }
            }
        }
        XCTAssertTrue(duplicates.isEmpty, "标签重叠：\(duplicates.joined(separator: "、"))")
    }

    func testThemeLookup() {
        XCTAssertEqual(PhotoThemeLibrary.theme(id: "people")?.title, "人像")
        XCTAssertNil(PhotoThemeLibrary.theme(id: "does-not-exist"))
        XCTAssertNil(PhotoThemeLibrary.theme(id: nil))
    }
}
