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

    /// 格子高度要含下方那两行说明，否则文字会压在下一张照片上。
    func testCellHeightsIncludeTheCaption() {
        let items = [TestSupport.makeItem(name: "a.jpg", aspect: 1.5)]
        let layout = MasonryLayoutEngine.layout(items: items, width: 1200)
        let imageHeight = MasonryLayoutEngine.cellHeight(
            for: items[0], columnWidth: layout.columnWidth)
        XCTAssertEqual(
            layout.itemHeights[0], imageHeight + MasonryLayoutEngine.captionHeight, accuracy: 0.001)
    }

    /// 网格上那行小字：分辨率 · 大小；分辨率还没读到时只显示大小。
    func testCaptionMetaText() {
        let url = URL(fileURLWithPath: "/tmp/a.jpg")
        // 尺寸和大小都没有（读不了的文件）：那一行不出现
        XCTAssertNil(MediaItem(url: url, kind: .photo).captionMetaText)

        // 只有大小（元数据还没补齐）：先显示大小
        let sizeOnly = MediaItem(url: url, kind: .photo, fileSize: 3_400_000)
        // 注意：ByteCountFormatter 用的是不换行空格（数字和单位不该被拆到两行）
        let size = ByteCountFormatter.string(fromByteCount: 3_400_000, countStyle: .file)
        XCTAssertEqual(sizeOnly.captionMetaText, size)

        // 都齐了：分辨率 · 大小
        let full = MediaItem(
            url: url, kind: .photo, fileSize: 3_400_000,
            pixelSize: CGSize(width: 5960, height: 3960))
        XCTAssertEqual(full.captionMetaText, "5960 × 3960 · \(size)")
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

    /// 显示密度：同一窗口宽度下，密度越高列数越少、单张越大。
    func testDensityChangesColumnCountAndPhotoWidth() {
        let width: CGFloat = 1440

        func columns(_ density: MasonryDensity) -> Int {
            MasonryLayoutEngine.columnCount(
                forWidth: width,
                minColumnWidth: density.minColumnWidth,
                spacing: density.spacing)
        }
        func photoWidth(_ density: MasonryDensity) -> CGFloat {
            MasonryLayoutEngine.columnWidth(
                forWidth: width,
                columns: columns(density),
                spacing: density.spacing)
        }

        // 1440pt 宽窗口：紧凑 5 列、标准 4 列、大图 3 列
        XCTAssertEqual(columns(.compact), 5)
        XCTAssertEqual(columns(.standard), 4)
        XCTAssertEqual(columns(.large), 3)

        // 单张照片越往后越大，且都大于各自的最小列宽
        XCTAssertLessThan(photoWidth(.compact), photoWidth(.standard))
        XCTAssertLessThan(photoWidth(.standard), photoWidth(.large))
        for density in MasonryDensity.allCases {
            XCTAssertGreaterThan(photoWidth(density), density.minColumnWidth)
        }

        // 间距也随密度变大
        XCTAssertLessThan(MasonryDensity.compact.spacing, MasonryDensity.standard.spacing)
        XCTAssertLessThan(MasonryDensity.standard.spacing, MasonryDensity.large.spacing)
    }
}
