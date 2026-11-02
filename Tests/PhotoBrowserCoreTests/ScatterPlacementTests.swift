import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 散落拼贴里手动挪小图（界面上的「拖一下换个位置」）。
///
/// 摆位本来是随机的（`seed` 决定），这里钉住的是「手动位移叠加在随机摆法之上」：
/// 位移按画布比例给、只动拖过的那张、挪到边就停住，整块不跑出画布。
final class ScatterPlacementTests: XCTestCase {

    func testTileOffsetMovesOnlyThatTile() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        let before = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage), images: images))
        XCTAssertEqual(before.tileRects.count, 3, "4 张素材 = 1 张底图 + 3 张小图")

        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileOffsets = [1: CGPoint(x: 0.1, y: 0.05)]
        let after = try XCTUnwrap(plan(options: options, images: images))

        let beforeRect = before.tileRects[1]
        let afterRect = after.tileRects[1]
        XCTAssertEqual(afterRect.size, beforeRect.size, "挪位置不该改大小")

        // 位移按画布比例算；走不满只能是顶到画布边了，那它就该正好贴着边。
        let wantedX = CGFloat(before.width) * 0.1
        let movedX = afterRect.minX - beforeRect.minX
        XCTAssertGreaterThan(movedX, 0, "往右拖该往右走")
        XCTAssertLessThanOrEqual(movedX, wantedX + 1, "不该走过头")
        if movedX < wantedX - 1 {
            XCTAssertEqual(afterRect.maxX, CGFloat(before.width), accuracy: 1, "没走满是因为顶到右边")
        }
        let wantedY = CGFloat(before.height) * 0.05
        let movedY = afterRect.minY - beforeRect.minY
        XCTAssertGreaterThan(movedY, 0, "往下拖该往下走")
        XCTAssertLessThanOrEqual(movedY, wantedY + 1)

        XCTAssertEqual(after.tileRects[0], before.tileRects[0], "没拖的那张一动都不该动")
        XCTAssertEqual(after.tileRects[2], before.tileRects[2])
    }

    func testTileOffsetIsClampedInsideTheCanvas() throws {
        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileOffsets = [0: CGPoint(x: 99, y: 99), 1: CGPoint(x: -99, y: -99)]
        let plan = try XCTUnwrap(
            plan(options: options, images: (0..<4).map { _ in solid(1200, 800) }))

        for rect in plan.tileRects {
            XCTAssertGreaterThanOrEqual(rect.minX, -0.5, "整块不该从左边跑出去")
            XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
            XCTAssertLessThanOrEqual(rect.maxX, CGFloat(plan.width) + 0.5, "整块不该从右边跑出去")
            XCTAssertLessThanOrEqual(rect.maxY, CGFloat(plan.height) + 0.5)
        }
    }

    /// 只给 2 张（底图 + 1 张小图）时，就只摆一格 —— 不循环复用，也不截块放大。
    func testTwoPhotosUseASingleWholePhotoTile() throws {
        let images = (0..<2).map { _ in solid(1200, 800) }
        let plan = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage), images: images))
        XCTAssertEqual(plan.tileRects.count, 1, "底图之外只有一张照片，就只摆一格")

        var tileSource: PhotoSource?
        for layer in plan.layers {
            if case let .photo(source, rect, _) = layer, plan.tileRects.contains(rect) {
                tileSource = source
            }
        }
        let source = try XCTUnwrap(tileSource)
        XCTAssertEqual(source.index, 1, "底图是第 1 张，小图用第 2 张")
        XCTAssertNil(source.crop, "用整张照片，不再截一块再放大")

        // 一格也不能小到看不清：至少占画布的四成半。
        let rect = plan.tileRects[0]
        XCTAssertGreaterThan(rect.width, CGFloat(plan.width) * 0.45)
        XCTAssertGreaterThan(rect.height, CGFloat(plan.height) * 0.25)
        XCTAssertEqual(
            rect.width / rect.height,
            CGFloat(images[1].width) / CGFloat(images[1].height),
            accuracy: 0.01,
            "小图必须保持原图比例")
        XCTAssertGreaterThanOrEqual(rect.minX, 0, "整格都在画布里")
        XCTAssertGreaterThanOrEqual(rect.minY, 0)
        XCTAssertLessThanOrEqual(rect.maxX, CGFloat(plan.width))
        XCTAssertLessThanOrEqual(rect.maxY, CGFloat(plan.height))
    }

    func testScatterTilesKeepTheirSourceAspectRatios() throws {
        let images = [
            solid(1200, 800),
            solid(800, 1200),
            solid(1600, 900),
            solid(1000, 1000)
        ]
        let plan = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage), images: images))

        XCTAssertEqual(plan.tileRects.count, plan.sourceIndices.count)
        for (tileIndex, rect) in plan.tileRects.enumerated() {
            let image = images[plan.sourceIndices[tileIndex]]
            XCTAssertEqual(
                rect.width / rect.height,
                CGFloat(image.width) / CGFloat(image.height),
                accuracy: 0.01,
                "第 \(tileIndex) 张散落图片不能拉伸或裁切")
        }
    }

    /// 拖动要能从「图层」认出「这是第几张小图」—— 底图也占满整个画布，光看下标分不出来。
    func testTileIndexTellsTilesFromTheBackdrop() throws {
        let plan = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage),
                 images: (0..<4).map { _ in solid(1200, 800) }))

        var backdrop: CGRect?
        for layer in plan.layers {
            if case let .dimmedPhoto(_, rect, _, _) = layer { backdrop = rect }
        }
        let backdropRect = try XCTUnwrap(backdrop)
        XCTAssertEqual(backdropRect, CGRect(x: 0, y: 0, width: plan.width, height: plan.height))
        XCTAssertNil(plan.tileIndex(forRect: backdropRect), "底图不是小图，不该被当成能挪的那张")

        for (index, rect) in plan.tileRects.enumerated() {
            XCTAssertEqual(plan.tileIndex(forRect: rect), index)
            XCTAssertNotNil(plan.photoLayer(atCanvasPoint: CGPoint(x: rect.midX, y: rect.midY)),
                            "小图中心应该有照片层")
        }
    }

    // MARK: - 小工具

    private func plan(options: LayoutOptions, images: [CGImage]) -> LayoutPlan? {
        LayoutPlanner.plan(kind: .scatterCollage, options: options, sources: images)
    }

    private func solid(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor(red: 200, green: 100, blue: 50).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
