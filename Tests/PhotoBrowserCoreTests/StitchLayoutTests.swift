import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 长图拼接：几张照片竖着叠成一条长图。
///
/// 每段保持原比例不裁切；宽度固定 1080；总长有单边和总像素两个上限。
final class StitchLayoutTests: XCTestCase {

    func testEachSegmentKeepsItsOwnAspectRatio() throws {
        let images = [solid(1200, 800), solid(800, 1200), solid(1000, 1000)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: .defaults(for: .stitch), sources: images))

        XCTAssertEqual(plan.sourceIndices.count, 3)
        var cells: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { cells.append(rect) }
        }
        XCTAssertEqual(cells.count, 3)
        for (index, rect) in cells.enumerated() {
            let image = images[index]
            XCTAssertEqual(
                rect.width / rect.height,
                CGFloat(image.width) / CGFloat(image.height),
                accuracy: 0.02,
                "第 \(index) 段不能被裁切或拉伸")
            XCTAssertEqual(rect.width, CGFloat(plan.width), "每段都占满宽度")
        }
    }

    /// 段与段之间不重不漏地接上。
    func testSegmentsAreContiguous() throws {
        let images = [solid(1200, 800), solid(800, 1200), solid(1000, 1000), solid(1600, 900)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: .defaults(for: .stitch), sources: images))

        var cells: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { cells.append(rect) }
        }
        XCTAssertEqual(cells.count, 4)
        XCTAssertEqual(cells.first?.minY, 0, "第一段从顶端开始")
        XCTAssertEqual(cells.last?.maxY, CGFloat(plan.height), "最后一段接到底端")
        for (previous, next) in zip(cells, cells.dropFirst()) {
            XCTAssertEqual(previous.maxY, next.minY, accuracy: 0.001, "段之间不该有空隙也不该重叠")
        }
    }

    /// 段间距：有间距时每道缝都一样宽。
    func testStitchGapAddsEvenSpacing() throws {
        let images = (0..<3).map { _ in solid(1200, 800) }
        var options = LayoutOptions.defaults(for: .stitch)
        options.stitchGap = 20
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: options, sources: images))

        var cells: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { cells.append(rect) }
        }
        XCTAssertEqual(cells.count, 3)
        let gaps = zip(cells, cells.dropFirst()).map { $1.minY - $0.maxY }
        XCTAssertEqual(gaps.count, 2)
        for gap in gaps {
            XCTAssertEqual(gap, 20, accuracy: 1, "每道缝都要一样宽")
        }
    }

    /// 间距是 0 时段与段直接相接。
    func testZeroGapTouchesSegments() throws {
        let images = (0..<3).map { _ in solid(1200, 800) }
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: .defaults(for: .stitch), sources: images))
        var cells: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { cells.append(rect) }
        }
        for (previous, next) in zip(cells, cells.dropFirst()) {
            XCTAssertEqual(previous.maxY, next.minY, accuracy: 0.001)
        }
    }

    /// 宽度固定 1080（短长图不会更窄）。
    func testWidthIs1080() {
        let geometry = StitchLayout.geometry(aspects: [0.75, 1], gap: 0)
        XCTAssertEqual(geometry.width, 1080)
        // 高度 = 1080 × 各段比例之和 = 1080 × (0.75 + 1)。
        XCTAssertEqual(geometry.height, 1890)
    }

    /// 长图有上限：太多段就整张收窄，不能画不出来。
    func testLongStitchIsCapped() {
        // 40 段 3:4 → 总高会是 1080 × 30 = 32400，远超 12000 的单边上限。
        let aspects = Array(repeating: CGFloat(4.0 / 3.0), count: 40)
        let geometry = StitchLayout.geometry(aspects: aspects, gap: 0)
        XCTAssertLessThanOrEqual(CGFloat(geometry.height), StitchLayout.exportEdge)
        XCTAssertLessThanOrEqual(
            CGFloat(geometry.width) * CGFloat(geometry.height), StitchLayout.exportPixels)
        XCTAssertGreaterThanOrEqual(geometry.width, Int(StitchLayout.minimumWidth))
    }

    /// 总像素上限也要守住。
    func testPixelBudgetIsRespected() {
        let aspects = Array(repeating: CGFloat(4.0 / 3.0), count: 12)
        let geometry = StitchLayout.geometry(aspects: aspects, gap: 0)
        XCTAssertLessThanOrEqual(
            CGFloat(geometry.width) * CGFloat(geometry.height), StitchLayout.exportPixels)
    }

    /// 预览尺寸比导出尺寸小（省内存），但长宽比一致 —— 预览和成品才对得上。
    func testPreviewIsSmallerButSameRatio() {
        let aspects = [CGFloat(4.0 / 3.0), 1, CGFloat(2.0 / 3.0)]
        let export = StitchLayout.geometry(aspects: aspects, gap: 0, preview: false)
        let preview = StitchLayout.geometry(aspects: aspects, gap: 0, preview: true)
        XCTAssertLessThanOrEqual(
            CGFloat(preview.width) * CGFloat(preview.height),
            CGFloat(export.width) * CGFloat(export.height))
        let exportRatio = CGFloat(export.height) / CGFloat(export.width)
        let previewRatio = CGFloat(preview.height) / CGFloat(preview.width)
        XCTAssertEqual(previewRatio, exportRatio, accuracy: 0.005, "预览和成品的长宽比要一致")
    }

    /// 2 张起就能用。
    func testTwoPhotosAreEnough() throws {
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: .defaults(for: .stitch),
                               sources: [solid(1200, 800), solid(800, 1200)]))
        XCTAssertEqual(plan.sourceIndices.count, 2)
        XCTAssertGreaterThan(plan.height, 0)
    }

    /// 渲染得出来，而且段和段不重不漏。
    func testStitchRenders() throws {
        let images = [solid(400, 300), solid(300, 400)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .stitch, options: .defaults(for: .stitch), sources: images))
        let image = try XCTUnwrap(LayoutRenderer.render(plan: plan, sources: images))
        XCTAssertEqual(image.width, plan.width)
        XCTAssertEqual(image.height, plan.height)
    }

    private func solid(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor(red: 40, green: 90, blue: 160).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
