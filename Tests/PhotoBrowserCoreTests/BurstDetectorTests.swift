import XCTest
@testable import PhotoBrowserCore

/// 连拍检测是纯逻辑（时间 + 特征距离），所以测试全部用造出来的数据 ——
/// 真实素材只用来**校准阈值**（`--selftest-burst`），不该混进单测里当断言依据。
final class BurstDetectorTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func item(_ name: String, seconds: TimeInterval, rating: Int = 0) -> MediaItem {
        var item = MediaItem(
            url: URL(fileURLWithPath: "/photos/\(name)"),
            kind: .photo,
            captureDate: base.addingTimeInterval(seconds))
        item.pixelSize = CGSize(width: 1000, height: 1000)
        return item
    }

    func testGroupsConsecutiveShots() {
        let items = [
            item("a.jpg", seconds: 0),
            item("b.jpg", seconds: 2),
            item("c.jpg", seconds: 4),
            item("d.jpg", seconds: 600),   // 十分钟后，另起一串
        ]
        let features: [String: [Float]] = [
            "/photos/a.jpg": [0, 0],
            "/photos/b.jpg": [0, 0.1],
            "/photos/c.jpg": [0, 0.15],
            "/photos/d.jpg": [9, 9],
        ]
        let groups = BurstDetector.groups(among: items, features: features)
        XCTAssertEqual(groups.count, 1, "只有前三张是一串（第四张时间隔太远）")
        XCTAssertEqual(groups[0].items.map(\.fileName), ["a.jpg", "b.jpg", "c.jpg"])
        XCTAssertEqual(groups[0].keeper.fileName, "a.jpg", "没有评分时留最早的那张")
    }

    /// 同一段时间里拍的另一件事（距离远）不该被并进来 —— 这正是特征值存在的意义。
    func testTimeAdjacentButVisuallyDifferentIsNotAGroup() {
        let items = [item("a.jpg", seconds: 0), item("b.jpg", seconds: 1)]
        let features: [String: [Float]] = [
            "/photos/a.jpg": [0, 0],
            "/photos/b.jpg": [5, 5],   // 距离远超阈值
        ]
        XCTAssertTrue(BurstDetector.groups(among: items, features: features).isEmpty)
    }

    /// 视觉很像但隔了很久（同一个景点不同天）也不该并 —— 连拍是时间上的概念。
    func testVisuallySimilarButFarApartInTimeIsNotAGroup() {
        let items = [item("a.jpg", seconds: 0), item("b.jpg", seconds: 86_400)]
        let features: [String: [Float]] = [
            "/photos/a.jpg": [0, 0],
            "/photos/b.jpg": [0, 0.01],
        ]
        XCTAssertTrue(BurstDetector.groups(among: items, features: features).isEmpty)
    }

    func testKeeperPrefersTheHighestRating() {
        let items = [
            item("a.jpg", seconds: 0),
            item("b.jpg", seconds: 1, rating: 4),
            item("c.jpg", seconds: 2),
        ]
        let features: [String: [Float]] = [
            "/photos/a.jpg": [0, 0],
            "/photos/b.jpg": [0, 0.1],
            "/photos/c.jpg": [0, 0.2],
        ]
        let groups = BurstDetector.groups(
            among: items,
            features: features,
            ratings: ["/photos/b.jpg": 4])
        XCTAssertEqual(groups.first?.keeper.fileName, "b.jpg", "打过分的优先")
        XCTAssertEqual(groups.first?.others.map(\.fileName), ["a.jpg", "c.jpg"])
    }

    func testMinimumCountIsTwo() {
        let items = [item("a.jpg", seconds: 0)]
        let features: [String: [Float]] = ["/photos/a.jpg": [0, 0]]
        XCTAssertTrue(BurstDetector.groups(among: items, features: features).isEmpty, "一张不成组")
    }

    func testItemsWithoutFeatureOrTimeAreIgnored() {
        let items = [item("a.jpg", seconds: 0), item("b.jpg", seconds: 1)]
        let features: [String: [Float]] = ["/photos/a.jpg": [0, 0]]   // b 没有特征值
        XCTAssertTrue(BurstDetector.groups(among: items, features: features).isEmpty)
    }

    func testGroupsAreDeterministic() {
        let items = [
            item("a.jpg", seconds: 0),
            item("b.jpg", seconds: 1),
            item("c.jpg", seconds: 2),
        ]
        let features: [String: [Float]] = [
            "/photos/a.jpg": [0, 0],
            "/photos/b.jpg": [0, 0.1],
            "/photos/c.jpg": [0, 0.2],
        ]
        let first = BurstDetector.groups(among: items, features: features)
        let second = BurstDetector.groups(among: items, features: features)
        XCTAssertEqual(first.map(\.keeper.id), second.map(\.keeper.id))
        XCTAssertEqual(first.map { $0.items.map(\.id) }, second.map { $0.items.map(\.id) })
    }
}
