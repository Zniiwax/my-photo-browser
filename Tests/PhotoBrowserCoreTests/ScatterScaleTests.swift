import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 散落拼贴里的小图缩放（触控板捏合）。
///
/// 缩放的是**小图本身**（导出也跟着变），围绕捏合点进行，
/// 而且小图必须整块留在画布里 —— 超出就钉在边上。
final class ScatterScaleTests: XCTestCase {

    func testScaleEnlargesOnlyThatTile() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        let before = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage), images: images))

        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileScales = [1: 1.8]
        let after = try XCTUnwrap(plan(options: options, images: images))

        XCTAssertEqual(after.tileRects.count, before.tileRects.count)
        let grown = after.tileRects[1]
        let original = before.tileRects[1]
        XCTAssertEqual(grown.width / original.width, 1.8, accuracy: 0.02, "宽要按倍率放大")
        XCTAssertEqual(grown.height / original.height, 1.8, accuracy: 0.02, "高要按倍率放大")

        XCTAssertEqual(after.tileRects[0], before.tileRects[0], "没捏的那张一动都不该动")
        XCTAssertEqual(after.tileRects[2], before.tileRects[2])
    }

    func testScaleKeepsAspectRatio() throws {
        let images = [solid(1200, 800), solid(800, 1200), solid(1600, 900), solid(1000, 1000)]
        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileScales = [0: 1.5, 1: 0.6, 2: 2.2]
        let plan = try XCTUnwrap(plan(options: options, images: images))

        for (index, rect) in plan.tileRects.enumerated() {
            let image = images[plan.sourceIndices[index]]
            XCTAssertEqual(
                rect.width / rect.height,
                CGFloat(image.width) / CGFloat(image.height),
                accuracy: 0.02,
                "第 \(index) 张缩放后不能变形")
        }
    }

    /// 缩放围绕锚点进行：锚点是捏住的那个点，它在画面上的绝对位置不该动。
    func testScaleKeepsTheAnchorPointFixed() throws {
        let canvas = CGSize(width: 1080, height: 1440)
        let base = CGRect(x: 300, y: 400, width: 200, height: 150)
        let anchor = CGPoint(x: 0.2, y: 0.3)

        let rect = ScatterTile.scaled(
            base: base, scale: 2, anchor: anchor, offset: .zero, canvas: canvas)
        let anchorBefore = CGPoint(
            x: base.minX + base.width * anchor.x,
            y: base.minY + base.height * anchor.y)
        let anchorAfter = CGPoint(
            x: rect.minX + rect.width * anchor.x,
            y: rect.minY + rect.height * anchor.y)
        XCTAssertEqual(anchorBefore.x, anchorAfter.x, accuracy: 0.001, "锚点的横向位置不该动")
        XCTAssertEqual(anchorBefore.y, anchorAfter.y, accuracy: 0.001, "锚点的纵向位置不该动")
    }

    /// 计划层面：锚点固定（小图没有被钉到边上时）。
    func testPlannedScaleKeepsTheAnchorFixed() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        let before = try XCTUnwrap(
            plan(options: LayoutOptions.defaults(for: .scatterCollage), images: images))
        let base = try XCTUnwrap(before.tileBaseRects[safe: 0])
        let anchor = CGPoint(x: 0.2, y: 0.3)

        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileAnchors = [0: anchor]
        options.tileScales = [0: 1.5]
        let after = try XCTUnwrap(plan(options: options, images: images))

        // 小图被钉到边上时锚点会跟着动；没被钉住时锚点必须原地不动。
        let scaled = after.tileRects[0]
        let anchorBefore = CGPoint(
            x: base.minX + base.width * anchor.x,
            y: base.minY + base.height * anchor.y)
        let anchorAfter = CGPoint(
            x: scaled.minX + scaled.width * anchor.x,
            y: scaled.minY + scaled.height * anchor.y)
        let pinned = scaled.minX != after.tileRects[0].minX
            || scaled.maxX >= CGFloat(after.width) - 0.5
            || scaled.minY <= 0.5
            || scaled.maxY >= CGFloat(after.height) - 0.5
        if !pinned {
            XCTAssertEqual(anchorBefore.x, anchorAfter.x, accuracy: 1.5)
            XCTAssertEqual(anchorBefore.y, anchorAfter.y, accuracy: 1.5)
        }
    }

    /// 小图始终完整落在画布内：放大了顶出去，就钉在边上。
    func testScaledTileStaysInsideTheCanvas() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileScales = [0: 2.6, 1: 2.6, 2: 2.6]
        options.tileOffsets = [0: CGPoint(x: 0.4, y: 0.4)]
        let plan = try XCTUnwrap(plan(options: options, images: images))

        for rect in plan.tileRects {
            XCTAssertGreaterThanOrEqual(rect.minX, -0.5, "整块不该从左边跑出去")
            XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
            XCTAssertLessThanOrEqual(rect.maxX, CGFloat(plan.width) + 0.5, "整块不该从右边跑出去")
            XCTAssertLessThanOrEqual(rect.maxY, CGFloat(plan.height) + 0.5)
        }
    }

    /// 位移和缩放一起用：先缩放再挪位置，两者的结果要能叠加。
    func testScaleAndOffsetCombine() {
        let canvas = CGSize(width: 1080, height: 1440)
        let base = CGRect(x: 300, y: 400, width: 200, height: 150)
        let anchor = CGPoint(x: 0.5, y: 0.5)
        let offset = CGPoint(x: 0.05, y: 0.05)

        let rect = ScatterTile.scaled(
            base: base, scale: 1.5, anchor: anchor, offset: offset, canvas: canvas)
        // 位移按画布比例折成像素；放大出来的那一半从锚点往外撑。
        let expectedX = base.minX + canvas.width * offset.x - base.width * 0.5 * (1.5 - 1)
        let expectedY = base.minY + canvas.height * offset.y - base.height * 0.5 * (1.5 - 1)
        XCTAssertEqual(rect.minX, expectedX, accuracy: 0.001)
        XCTAssertEqual(rect.minY, expectedY, accuracy: 0.001)
        XCTAssertEqual(rect.width, base.width * 1.5, accuracy: 0.001)
        XCTAssertEqual(rect.height, base.height * 1.5, accuracy: 0.001)
    }

    /// 计划层面：缩放之后位移照样生效（小图确实挪了位置）。
    func testPlannedTileStillMovesWhenScaled() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tileScales = [1: 1.4]
        let plain = try XCTUnwrap(plan(options: options, images: images))

        var moved = options
        moved.tileOffsets = [1: CGPoint(x: 0.03, y: 0)]
        let shifted = try XCTUnwrap(plan(options: moved, images: images))

        let before = plain.tileRects[1]
        let after = shifted.tileRects[1]
        XCTAssertEqual(after.size, before.size, "挪位置不该改大小")
        let dx = after.minX - before.minX
        XCTAssertGreaterThan(dx, 0, "往右挪该往右走")
        XCTAssertLessThanOrEqual(dx, CGFloat(plain.width) * 0.03 + 1.5)
    }

    /// 倍率的上下限和「不许超过画布」的限制。
    func testScaleIsClamped() {
        let canvas = CGSize(width: 1080, height: 1440)

        // 下限 0.4。
        XCTAssertEqual(
            ScatterTile.clampedScale(0.01, upper: 2), ScatterTile.minScale, accuracy: 0.0001)
        // 上限 2.6（画布装得下的时候）。
        XCTAssertEqual(
            ScatterTile.clampedScale(99, upper: 2.6), 2.6, accuracy: 0.0001)
        // 小图比画布还大时，上限跟着画布走。
        let huge = CGRect(x: 0, y: 0, width: 1080, height: 1440)
        let upper = ScatterTile.upperScale(base: huge, canvas: canvas)
        XCTAssertEqual(upper, 1.0, accuracy: 0.0001, "整张画布那么大的小图只能放大到 1 倍")
        XCTAssertEqual(
            ScatterTile.clampedScale(5, upper: upper), 1.0, accuracy: 0.0001)
    }

    /// 钳制之后要把位移反解回状态 —— 否则下一次手势算出来的坐标和画面对不上。
    func testOffsetRoundTripsThroughTheClamp() {
        let canvas = CGSize(width: 1080, height: 1440)
        let base = CGRect(x: 800, y: 1200, width: 300, height: 200)
        let scale: CGFloat = 2.4
        let anchor = CGPoint(x: 0.5, y: 0.5)

        let raw = ScatterTile.scaled(
            base: base, scale: scale, anchor: anchor, offset: .zero, canvas: canvas)
        let clamped = ScatterTile.clamped(raw, canvas: canvas)
        let offset = ScatterTile.offset(
            forClamped: clamped, base: base, scale: scale, anchor: anchor, canvas: canvas)

        // 反解出来的位移再算一遍，应该得到同一个（钳制后的）矩形。
        let again = ScatterTile.clamped(
            ScatterTile.scaled(
                base: base, scale: scale, anchor: anchor, offset: offset, canvas: canvas),
            canvas: canvas)
        XCTAssertEqual(again.minX, clamped.minX, accuracy: 0.01)
        XCTAssertEqual(again.minY, clamped.minY, accuracy: 0.01)
        XCTAssertEqual(again.width, clamped.width, accuracy: 0.01)
    }

    /// 捏合中心换算成锚点：捏在小图中间，锚点就该是 0.5。
    func testAnchorFromCanvasPoint() {
        let canvas = CGSize(width: 1080, height: 1440)
        let base = CGRect(x: 100, y: 200, width: 400, height: 300)
        let anchor = ScatterTile.anchor(
            atCanvasPoint: CGPoint(x: 300, y: 350), base: base, offset: .zero, canvas: canvas)
        XCTAssertEqual(anchor.x, 0.5, accuracy: 0.001)
        XCTAssertEqual(anchor.y, 0.5, accuracy: 0.001)

        // 捏在左上角附近。
        let corner = ScatterTile.anchor(
            atCanvasPoint: CGPoint(x: 100, y: 200), base: base, offset: .zero, canvas: canvas)
        XCTAssertEqual(corner.x, 0, accuracy: 0.001)
        XCTAssertEqual(corner.y, 0, accuracy: 0.001)
    }

    /// 拖拽边界：缩放后的小图要能整块留在画布内。
    func testOffsetLimitsFollowTheScale() {
        let canvas = CGSize(width: 1080, height: 1440)
        let base = CGRect(x: 100, y: 100, width: 300, height: 200)
        let scale: CGFloat = 2
        let limits = ScatterTile.offsetLimits(
            base: base, scale: scale, anchor: CGPoint(x: 0.5, y: 0.5), canvas: canvas)
        // 放大两倍后宽 600，锚点在中间，左边界往右挪了 150。
        let shift: CGFloat = 300 * 0.5 * (1 - scale)
        let expectedMin: CGFloat = (-100 - shift) / 1080
        let expectedMax: CGFloat = (1080 - 600 - 100 - shift) / 1080
        XCTAssertEqual(limits.minX, expectedMin, accuracy: 0.0001)
        XCTAssertEqual(limits.maxX, expectedMax, accuracy: 0.0001)
        // 放大之后小图更宽，能挪的范围就变窄了。
        XCTAssertGreaterThan(limits.minX, 0, "放大后没法再往左挪了")
        XCTAssertLessThan(limits.maxX, 1, "放大后没法再往右挪了")
        XCTAssertLessThan(limits.maxX - limits.minX, 1)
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

extension Array {
    /// 取下标，越界返回 nil（测试里不想每次都写 unwrap）。
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
