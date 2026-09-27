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
}
