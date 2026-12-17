import XCTest
import CoreGraphics
import ImageIO
@testable import PhotoBrowserCore

/// 横竖混拼：横图竖图一起排，每张保持原比例，不裁不拉伸。
final class MixedPackLayoutTests: XCTestCase {

    func testDefaultBackgroundIsExplicitBlack() throws {
        let images = [solid(40, 30), solid(30, 40)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))
        XCTAssertEqual(
            plan.layers.first,
            .solid(rect: CGRect(origin: .zero, size: plan.canvasSize), color: .black))
    }

    func testBackgroundAppliesToPreviewAndBothExportFormats() throws {
        let images = [solid(180, 130), solid(130, 180)]
        for native in [false, true] {
            for background in [LayoutOptions.PackBackground.black, .white] {
                var options = LayoutOptions.defaults(for: .mixedPack)
                options.canvas = CGSize(width: 350, height: 350)
                options.packPadding = 0.06
                options.packNativeSize = native
                options.packBackground = background
                let expected = background == .black ? 0 : 255
                for preview in [true, false] {
                    let plan = try XCTUnwrap(
                        LayoutPlanner.plan(kind: .mixedPack, options: options, sources: images, preview: preview))
                    XCTAssertEqual(plan.colors["bg_color"], background.color)
                    let image = try XCTUnwrap(LayoutRenderer.render(plan: plan, sources: images))
                    XCTAssertEqual(try marginPixel(image), [expected, expected, expected])
                    if !preview {
                        for format in [ExportFormat.png, .jpg] {
                            let data = try XCTUnwrap(LayoutExporter.data(image, format: format))
                            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                            for channel in try marginPixel(decoded) {
                                // JPEG 的边缘块可能有少量压缩误差；PNG 必须逐像素完全一致。
                                XCTAssertEqual(channel, expected, accuracy: format == .png ? 0 : 6)
                            }
                        }
                    }
                }
            }
        }
    }

    private func marginPixel(_ image: CGImage) throws -> [Int] {
        let corner = try XCTUnwrap(image.cropping(to: CGRect(x: 2, y: 2, width: 1, height: 1)))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<3).map { Int(pixel[$0]) }
    }

    func testEachPhotoKeepsItsOwnAspectRatio() throws {
        let images = [solid(1200, 800), solid(800, 1200), solid(600, 1800), solid(1600, 900)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))

        let rects = photoRects(in: plan)
        XCTAssertEqual(rects.count, images.count)
        for (index, rect) in rects.enumerated() {
            let image = images[index]
            XCTAssertEqual(
                rect.width / rect.height,
                CGFloat(image.width) / CGFloat(image.height),
                accuracy: 0.02,
                "第 \(index) 张不能被裁切或拉伸")
        }
    }

    func testPlacementsDoNotOverlap() throws {
        let images = [solid(1200, 800), solid(800, 1200), solid(600, 1800),
                      solid(1600, 900), solid(1000, 1000), solid(2000, 700)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))
        let rects = photoRects(in: plan)
        for (left, right) in zip(rects, rects.dropFirst()) {
            XCTAssertFalse(left.intersects(right), "两张照片不能叠在一起")
        }
        for rect in rects {
            XCTAssertLessThanOrEqual(rect.minX, plan.canvasSize.width)
            XCTAssertLessThanOrEqual(rect.minY, plan.canvasSize.height)
        }
    }

    func testCanvasFollowsSquarePreset() throws {
        let images = (0..<6).map { _ in solid(1200, 800) }
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))
        XCTAssertEqual(plan.width, 1080)
        XCTAssertEqual(plan.height, 1080)
    }

    func testLandscapePresetChangesCanvas() throws {
        let images = (0..<5).map { _ in solid(1200, 800) }
        var options = LayoutOptions.defaults(for: .mixedPack)
        options.ratio = .r16x9
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: options, sources: images))
        XCTAssertEqual(plan.width, 1920)
        XCTAssertEqual(plan.height, 1080)
    }

    func test2xCanvasDoubles() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        var options = LayoutOptions.defaults(for: .mixedPack)
        options.canvasScale = .x2
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: options, sources: images))
        XCTAssertEqual(plan.width, 2160)
        XCTAssertEqual(plan.height, 2160)
    }

    func testGapCreatesVisibleSpace() throws {
        let images = (0..<4).map { _ in solid(1200, 800) }
        var tight = LayoutOptions.defaults(for: .mixedPack)
        tight.packGap = 0
        var loose = LayoutOptions.defaults(for: .mixedPack)
        loose.packGap = 0.05
        let tightPlan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: tight, sources: images))
        let loosePlan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: loose, sources: images))
        let tightGap = minimumGap(in: tightPlan)
        let looseGap = minimumGap(in: loosePlan)
        XCTAssertGreaterThan(looseGap, tightGap)
    }

    func testNativeModeUsesSourcePixels() {
        let sizes = [CGSize(width: 3000, height: 2000), CGSize(width: 2000, height: 3000)]
        let geometry = MixedPackLayout.geometry(
            sourceSizes: sizes, targetSize: nil, gap: 0.012, padding: 0.02,
            native: true, preview: false)
        XCTAssertEqual(geometry.placements.count, 2)
        XCTAssertEqual(geometry.placements[0].rect.width, 3000, accuracy: 1)
        XCTAssertEqual(geometry.placements[0].rect.height, 2000, accuracy: 1)
        XCTAssertEqual(geometry.placements[1].rect.width, 2000, accuracy: 1)
        XCTAssertEqual(geometry.placements[1].rect.height, 3000, accuracy: 1)
        XCTAssertFalse(geometry.clamped)
    }

    /// 用户报的问题：一张横图后面跟着的竖图，应该回头填横图右边的空档，
    /// 而不是老老实实排到下一行、留一大片黑。
    func testNativePackingFillsGapBesideLandscape() {
        let sizes = [
            CGSize(width: 6000, height: 4000),  // 横图
            CGSize(width: 2000, height: 3000),  // 竖图，宽度只有横图的 1/3
            CGSize(width: 2000, height: 3000)
        ]
        let geometry = MixedPackLayout.geometry(
            sourceSizes: sizes, targetSize: nil, gap: 0.01, padding: 0.02,
            native: true, preview: false)
        XCTAssertEqual(geometry.placements.count, 3)

        // 两张竖图里至少有一张被塞进第一张横图的右侧：
        // 它的 y 和横图相同（顶部对齐），x 在横图右边。
        let landscape = geometry.placements[0].rect
        let beside = geometry.placements.dropFirst().filter {
            $0.rect.minY <= landscape.minY + 1 && $0.rect.minX >= landscape.maxX - 1
        }
        XCTAssertFalse(beside.isEmpty, "竖图应该填到横图右边的空档里，而不是换行")

        // 而且画布不能比「所有行堆起来」还高。
        XCTAssertLessThan(geometry.canvasSize.height, 13000)
    }

    func testNativePackingHasNoOverlap() {
        let sizes = [
            CGSize(width: 6000, height: 4000), CGSize(width: 2000, height: 3000),
            CGSize(width: 3000, height: 2000), CGSize(width: 1500, height: 2600),
            CGSize(width: 4500, height: 3000)
        ]
        let geometry = MixedPackLayout.geometry(
            sourceSizes: sizes, targetSize: nil, gap: 0.012, padding: 0.02,
            native: true, preview: false)
        let rects = geometry.placements.map(\.rect)
        XCTAssertEqual(rects.count, sizes.count)
        for i in rects.indices {
            for j in rects.indices where j > i {
                XCTAssertFalse(rects[i].intersects(rects[j]), "\(i) 和 \(j) 不能重叠")
            }
            XCTAssertLessThanOrEqual(rects[i].minX, geometry.canvasSize.width)
            XCTAssertLessThanOrEqual(rects[i].minY, geometry.canvasSize.height)
        }
    }

    func testNativeModeClampsAbsurdCanvas() {
        let sizes = (0..<16).map { _ in CGSize(width: 9000, height: 6000) }
        let geometry = MixedPackLayout.geometry(
            sourceSizes: sizes, targetSize: nil, gap: 0.012, padding: 0.02,
            native: true, preview: false)
        XCTAssertLessThanOrEqual(geometry.canvasSize.width, MixedPackLayout.nativeExportEdge)
        XCTAssertLessThanOrEqual(geometry.canvasSize.height, MixedPackLayout.nativeExportEdge)
        XCTAssertLessThanOrEqual(
            geometry.canvasSize.width * geometry.canvasSize.height,
            MixedPackLayout.nativeExportPixels)
        XCTAssertTrue(geometry.clamped)
    }

    func testMoreThan72PhotosAreTruncated() throws {
        let images = (0..<80).map { _ in solid(1000, 700) }
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))
        XCTAssertEqual(plan.sourceIndices.count, 72)
        XCTAssertTrue(plan.notes.contains(.truncated(used: 72, ignored: 8)))
    }

    func testRendersWithMixedOrientations() throws {
        let images = [solid(400, 300), solid(300, 400), solid(600, 200)]
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: .defaults(for: .mixedPack), sources: images))
        let image = try XCTUnwrap(LayoutRenderer.render(plan: plan, sources: images))
        XCTAssertEqual(image.width, plan.width)
        XCTAssertEqual(image.height, plan.height)
    }

    /// 混拼可以手动平移，但只挪位置 —— 尺寸不变，也不许挪出画布。
    func testTileOffsetMovesWithoutResizingOrEscapingCanvas() throws {
        let images = [solid(1200, 800), solid(800, 1200)]
        var options = LayoutOptions.defaults(for: .mixedPack)
        options.tileOffsets = [0: CGPoint(x: 10, y: 10)]  // 远远超出画布
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .mixedPack, options: options, sources: images))

        XCTAssertEqual(plan.tileRects.count, 2)
        XCTAssertEqual(plan.tileBaseRects.count, 2)
        let moved = try XCTUnwrap(plan.tileRects.first)
        let base = try XCTUnwrap(plan.tileBaseRects.first)
        XCTAssertEqual(moved.width, base.width, accuracy: 0.5)
        XCTAssertEqual(moved.height, base.height, accuracy: 0.5)
        XCTAssertLessThanOrEqual(moved.minX, plan.canvasSize.width - moved.width + 1)
        XCTAssertLessThanOrEqual(moved.minY, plan.canvasSize.height - moved.height + 1)
        XCTAssertGreaterThanOrEqual(moved.minX, -1)
        XCTAssertGreaterThanOrEqual(moved.minY, -1)
    }

    // MARK: - helpers

    private func photoRects(in plan: LayoutPlan) -> [CGRect] {
        plan.layers.compactMap {
            if case let .photo(_, rect, _) = $0 { return rect }
            return nil
        }
    }

    private func minimumGap(in plan: LayoutPlan) -> CGFloat {
        let rects = photoRects(in: plan)
        guard rects.count > 1 else { return 0 }
        var best = CGFloat.greatestFiniteMagnitude
        for (left, right) in zip(rects, rects.dropFirst()) {
            let horizontal = right.minX - left.maxX
            let vertical = right.minY - left.maxY
            best = min(best, max(horizontal, vertical))
        }
        return best == CGFloat.greatestFiniteMagnitude ? 0 : best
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
