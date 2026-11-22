import XCTest
@testable import PhotoBrowserCore

final class MediaSortingTests: XCTestCase {

    private func item(_ name: String, date: Date? = nil) -> MediaItem {
        MediaItem(url: URL(fileURLWithPath: "/tmp/\(name)"), kind: .photo, captureDate: date)
    }

    private func names(_ items: [MediaItem]) -> [String] { items.map(\.fileName) }

    // MARK: - 文件名

    func testFileNameAscendingKeepsScanOrder() {
        // 扫描顺序本身就是递归 + 自然排序（同目录文件相邻），升序不该重新打散。
        let items = [item("B-1.jpg"), item("B-2.jpg"), item("A-1.jpg")]
        let sorted = MediaSorting.sorted(items, by: .fileName, order: .ascending)
        XCTAssertEqual(names(sorted), ["B-1.jpg", "B-2.jpg", "A-1.jpg"])
    }

    func testFileNameDescendingMirrorsScanOrder() {
        let items = [item("B-1.jpg"), item("B-2.jpg"), item("A-1.jpg")]
        let sorted = MediaSorting.sorted(items, by: .fileName, order: .descending)
        XCTAssertEqual(names(sorted), ["A-1.jpg", "B-2.jpg", "B-1.jpg"])
    }

    // MARK: - 拍摄时间

    private var dated: [MediaItem] {
        [
            item("IMG_10.jpg", date: Date(timeIntervalSince1970: 300)),
            item("IMG_2.jpg", date: Date(timeIntervalSince1970: 100)),
            item("IMG_3.jpg", date: Date(timeIntervalSince1970: 200))
        ]
    }

    func testCaptureTimeAscending() {
        let sorted = MediaSorting.sorted(dated, by: .captureTime, order: .ascending)
        XCTAssertEqual(names(sorted), ["IMG_2.jpg", "IMG_3.jpg", "IMG_10.jpg"])
    }

    func testCaptureTimeDescendingIsTheExactReverse() {
        let sorted = MediaSorting.sorted(dated, by: .captureTime, order: .descending)
        XCTAssertEqual(names(sorted), ["IMG_10.jpg", "IMG_3.jpg", "IMG_2.jpg"])
    }

    func testTiesFallBackToNaturalFileNameOrder() {
        let sameMoment = Date(timeIntervalSince1970: 500)
        let items = [
            item("IMG_10.jpg", date: sameMoment),
            item("IMG_2.jpg", date: sameMoment)
        ]
        // localizedStandardCompare：IMG_2 在 IMG_10 前面，不是按字符逐个比。
        XCTAssertEqual(
            names(MediaSorting.sorted(items, by: .captureTime, order: .ascending)),
            ["IMG_2.jpg", "IMG_10.jpg"])
    }

    func testMissingCaptureTimeSortsFirstWhenAscending() {
        // 没有拍摄时间的（sortDate 为 distantPast）排在前面，而不是随机穿插。
        let items = [item("no-date.jpg"), item("dated.jpg", date: Date(timeIntervalSince1970: 10))]
        XCTAssertEqual(
            names(MediaSorting.sorted(items, by: .captureTime, order: .ascending)),
            ["no-date.jpg", "dated.jpg"])
        XCTAssertEqual(
            names(MediaSorting.sorted(items, by: .captureTime, order: .descending)),
            ["dated.jpg", "no-date.jpg"])
    }

    // MARK: - 边界

    func testEmptyList() {
        for key in MediaSortKey.allCases {
            for order in MediaSortOrder.allCases {
                XCTAssertTrue(MediaSorting.sorted([], by: key, order: order).isEmpty)
            }
        }
    }

    func testSingleItemIsUnchangedInBothDirections() {
        let single = [item("only.jpg", date: Date(timeIntervalSince1970: 1))]
        XCTAssertEqual(names(MediaSorting.sorted(single, by: .captureTime, order: .ascending)), ["only.jpg"])
        XCTAssertEqual(names(MediaSorting.sorted(single, by: .captureTime, order: .descending)), ["only.jpg"])
    }

    func testSortIsNotLossy() {
        let sorted = MediaSorting.sorted(dated, by: .captureTime, order: .descending)
        XCTAssertEqual(Set(sorted.map(\.id)), Set(dated.map(\.id)))
    }

    // MARK: - 删除之后顺序不变

    /// 删掉一张之后，**剩下那些的相对顺序必须和删除前完全一样**。
    ///
    /// 这条是网格不乱的关键：界面按 `displayItems` 的顺序显示，
    /// 顺序一变就等于「整墙重排」。曾经真的乱过 ——
    /// 删除路径没有重新排序，网格从「按拍摄时间」退回「按目录分段的扫描顺序」，
    /// 实测（274 个文件的库）删一张之后前 20 个位置有 19 个变了。
    ///
    /// 所以排序必须是**确定的、全序的**：同样的输入永远同样的输出，
    /// 少一个元素之后的顺序也必须是原来顺序去掉那一个。
    func testRemovingAnItemKeepsTheRestInTheSameOrder() {
        let items = [
            item("IMG_1.jpg", date: Date(timeIntervalSince1970: 100)),
            item("IMG_2.jpg", date: Date(timeIntervalSince1970: 200)),
            item("IMG_3.jpg", date: Date(timeIntervalSince1970: 300)),
            item("IMG_4.jpg", date: Date(timeIntervalSince1970: 400)),
        ]
        let before = MediaSorting.sorted(items, by: .captureTime, order: .ascending)
        XCTAssertEqual(names(before), ["IMG_1.jpg", "IMG_2.jpg", "IMG_3.jpg", "IMG_4.jpg"])

        // 删掉中间那张（扫描顺序里也在中间），重新排序。
        let removed = items[2]
        let remaining = items.filter { $0.id != removed.id }
        let after = MediaSorting.sorted(remaining, by: .captureTime, order: .ascending)

        XCTAssertEqual(names(after), ["IMG_1.jpg", "IMG_2.jpg", "IMG_4.jpg"])
        XCTAssertEqual(
            after.map(\.id),
            before.filter { $0.id != removed.id }.map(\.id),
            "剩下的相对顺序必须和删除前完全一致")
    }

    /// 同样的道理：把一张挪到素材表的最前面（模拟撤销时按原下标插回）也不能打乱顺序。
    func testReinsertingAtTheOriginalIndexKeepsTheOrder() {
        let items = [
            item("IMG_1.jpg", date: Date(timeIntervalSince1970: 100)),
            item("IMG_2.jpg", date: Date(timeIntervalSince1970: 200)),
            item("IMG_3.jpg", date: Date(timeIntervalSince1970: 300)),
        ]
        let before = MediaSorting.sorted(items, by: .captureTime, order: .ascending)

        // 扫描顺序被打乱：把第 2 张挪到最后。
        var shuffled = items
        let moved = shuffled.remove(at: 1)
        shuffled.append(moved)

        let after = MediaSorting.sorted(shuffled, by: .captureTime, order: .ascending)
        XCTAssertEqual(after.map(\.id), before.map(\.id))
    }
}
