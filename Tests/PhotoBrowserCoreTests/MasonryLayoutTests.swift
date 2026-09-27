import XCTest
@testable import PhotoBrowserCore

final class MasonryLayoutTests: XCTestCase {

    func testColumnCountAdaptsToWidth() {
        // 1280 宽：页面边距 32 * 2，最小列宽 240，间距 10 → 4 列
        XCTAssertEqual(
            MasonryLayoutEngine.columnCount(forWidth: 1280), 4)
        // 更宽的窗口增加列数，而不是无限放大单张照片
        XCTAssertGreaterThan(
            MasonryLayoutEngine.columnCount(forWidth: 1920),
            MasonryLayoutEngine.columnCount(forWidth: 1280))
        // 很窄的窗口至少保留 1 列
        XCTAssertEqual(MasonryLayoutEngine.columnCount(forWidth: 220), 1)
        XCTAssertEqual(MasonryLayoutEngine.columnCount(forWidth: 0), 1)
    }

    func testEveryItemIsPlacedExactlyOnce() {
        let items = (0..<250).map { index in
            TestSupport.makeItem(name: "IMG_\(index).jpg", aspect: [0.6, 1.0, 1.5, 2.0, 3.0][index % 5])
        }
        let layout = MasonryLayoutEngine.layout(items: items, width: 1400)

        let placed = layout.columns.flatMap { $0 }.sorted()
        XCTAssertEqual(placed, Array(0..<items.count))
        XCTAssertEqual(layout.itemHeights.count, items.count)
    }

    func testColumnHeightsAreBalanced() {
        let items = (0..<300).map { index in
            TestSupport.makeItem(name: "IMG_\(index).jpg", aspect: [0.55, 1.0, 1.5, 2.4][index % 4])
        }
        let layout = MasonryLayoutEngine.layout(items: items, width: 1600)

        XCTAssertGreaterThan(layout.columnCount, 1)
        let tallest = layout.columnHeights.max() ?? 0
        let shortest = layout.columnHeights.min() ?? 0
        // 各列高度差应当小于一张较高的照片，说明“放最矮列”的策略生效
        XCTAssertLessThan(tallest - shortest, layout.columnWidth * 1.6)
    }

    func testContentOrderIsMostlyPreserved() {
        // 顺序优先：第 0 个条目应当落在第 0 列
        let items = (0..<40).map { index in
            TestSupport.makeItem(name: "IMG_\(index).jpg", aspect: 1.5)
        }
        let layout = MasonryLayoutEngine.layout(items: items, width: 1200)
        XCTAssertEqual(layout.columns[0].first, 0)
        // 顺序大体连续：相邻条目不会跑到很远的列
        for columnIndex in layout.columns.indices {
            let column = layout.columns[columnIndex]
            for (offset, value) in column.enumerated() where offset > 0 {
                let previous = column[offset - 1]
                XCTAssertLessThanOrEqual(value - previous, layout.columnCount * 3)
            }
        }
    }

    func testExtremePanoramaGetsHeightCap() {
        let panorama = TestSupport.makeItem(name: "pano.jpg", aspect: 8.0)
        let portrait = TestSupport.makeItem(name: "portrait.jpg", aspect: 0.2)
        let width: CGFloat = 300

        let panoHeight = MasonryLayoutEngine.cellHeight(for: panorama, columnWidth: width)
        let portraitHeight = MasonryLayoutEngine.cellHeight(for: portrait, columnWidth: width)

        // 全景高度被限制在列宽的 1/3.2 左右，竖幅高度被限制在列宽的 2.5 倍以内
        XCTAssertGreaterThan(panoHeight, width / 4)
        XCTAssertLessThan(panoHeight, width / 2)
        XCTAssertLessThanOrEqual(portraitHeight, width * 2.6)
    }

    func testOffsetToItemIndex() {
        let items = (0..<60).map { index in
            TestSupport.makeItem(name: "IMG_\(index).jpg", aspect: 1.5)
        }
        let layout = MasonryLayoutEngine.layout(items: items, width: 1000)

        XCTAssertEqual(MasonryLayoutEngine.itemIndex(atOffset: 0, in: layout), 0)
        let middle = MasonryLayoutEngine.itemIndex(atOffset: layout.totalHeight / 2, in: layout)
        XCTAssertGreaterThan(middle, 0)
        XCTAssertLessThan(middle, items.count)
    }

    func testEmptyItemsDoesNotCrash() {
        let layout = MasonryLayoutEngine.layout(items: [], width: 1200)
        XCTAssertEqual(layout.totalHeight, 0)
        XCTAssertEqual(layout.itemHeights.count, 0)
    }
}
