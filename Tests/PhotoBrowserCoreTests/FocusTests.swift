import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 逐张的裁切位置（界面上的「拖一下换个位置」）。
///
/// 这条链是：拖动位移 → `CoverCrop.shiftedFocus` → 逐张写进 `photoFocus` →
/// `LayoutOptions.focusOverrides` → 规划 → 渲染。下面逐段钉住。
final class FocusTests: XCTestCase {

    // MARK: - 拖动 → 焦点

    /// 往右拖 = 焦点往左走（露出来的窗口相对图往左移）。
    func testDragMovesFocusTheOppositeWay() {
        let source = CGSize(width: 1600, height: 800)
        let rect = CGRect(x: 0, y: 0, width: 800, height: 800) // 横向可裁 800px
        let moved = CoverCrop.shiftedFocus(
            from: CGPoint(x: 0.5, y: 0.5),
            byCanvasDelta: CGSize(width: 200, height: 0),
            sourceSize: source,
            in: rect)
        XCTAssertEqual(moved.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(moved.y, 0.5, accuracy: 0.0001)
    }

    /// 拖到头就停住，不会越界。
    func testDragClampsAtBothEnds() {
        let source = CGSize(width: 1600, height: 800)
        let rect = CGRect(x: 0, y: 0, width: 800, height: 800)
        let far = CoverCrop.shiftedFocus(
            from: CGPoint(x: 0.5, y: 0.5),
            byCanvasDelta: CGSize(width: 9999, height: 0),
            sourceSize: source,
            in: rect)
        XCTAssertEqual(far.x, 0)

        let back = CoverCrop.shiftedFocus(
            from: CGPoint(x: 0.5, y: 0.5),
            byCanvasDelta: CGSize(width: -9999, height: 0),
            sourceSize: source,
            in: rect)
        XCTAssertEqual(back.x, 1)
    }

    /// 那个方向没有可裁的余地时原样不动 —— 拖了不该有任何反应。
    func testDragLeavesAnAxisWithoutRoomAlone() {
        // 源图 800×800 放进 800×400 的格子：横向刚好铺满，纵向多出 400。
        let moved = CoverCrop.shiftedFocus(
            from: CGPoint(x: 0.5, y: 0.5),
            byCanvasDelta: CGSize(width: 120, height: 0),
            sourceSize: CGSize(width: 800, height: 800),
            in: CGRect(x: 0, y: 0, width: 800, height: 400))
        XCTAssertEqual(moved.x, 0.5, accuracy: 0.0001)
    }

    // MARK: - 规划

    /// 单独调过的那张用它的位置，没调过的仍旧跟着整组默认值走。
    func testPlanAppliesPerPhotoFocus() {
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.focus = CGPoint(x: 0.1, y: 0.1)
        options.frames = 2
        options.focusOverrides = [1: CGPoint(x: 0.2, y: 0.9)]

        let images = [solid(1200, 800), solid(1200, 800)]
        let plan = try! XCTUnwrap(
            LayoutPlanner.plan(kind: .filmstrip, options: options, sources: images))
        let focuses = focusesBySource(plan)

        XCTAssertEqual(focuses[0]?.x ?? -1, 0.1, accuracy: 0.0001, "没调过的那张该跟着整组默认值")
        XCTAssertEqual(focuses[1]?.x ?? -1, 0.2, accuracy: 0.0001, "调过的那张该用它自己的")
        XCTAssertEqual(focuses[1]?.y ?? -1, 0.9, accuracy: 0.0001)
    }

    /// 命中判断：拿到的是覆盖在这个点上的那张照片。
    func testHitTestFindsThePhotoUnderThePoint() {
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.frames = 2
        let images = [solid(1200, 800), solid(1200, 800)]
        let plan = try! XCTUnwrap(
            LayoutPlanner.plan(kind: .filmstrip, options: options, sources: images))

        // 计划坐标原点在左上，第 1 条在上、第 2 条在下。
        let top = try! XCTUnwrap(plan.photoLayer(atCanvasPoint: CGPoint(x: plan.width / 2, y: 10)))
        XCTAssertEqual(top.source.index, 0)
        let bottom = try! XCTUnwrap(
            plan.photoLayer(atCanvasPoint: CGPoint(x: plan.width / 2, y: plan.height - 10)))
        XCTAssertEqual(bottom.source.index, 1)
    }

    /// 相框是「刚好放下」，没有可挪的余地 —— 界面据此不提示「拖动调位置」。
    func testFrameHasNothingToMove() {
        let images = [solid(1600, 1067)]
        let plan = try! XCTUnwrap(LayoutPlanner.plan(
            kind: .frame,
            options: LayoutOptions.defaults(for: .frame),
            sources: images))
        XCTAssertFalse(plan.hasMovablePhoto(sourceSizes: [CGSize(width: 1600, height: 1067)]))
    }

    // MARK: - 端到端：换了位置，露出来的那块真的变了

    func testMovingTheCropChangesWhatShowsInTheBand() {
        // 1600×1600：上半红、下半蓝。
        let images = [twoTone(width: 1600, height: 1600)]
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.ratio = .r16x9 // 1080 高的一条，纵向才有可裁的余地
        options.frames = 1

        options.focusOverrides = [0: CGPoint(x: 0.5, y: 0)]
        let top = try! XCTUnwrap(render(options: options, images: images))
        let topCenter = try! XCTUnwrap(pixel(in: top, x: top.width / 2, y: top.height / 2))
        XCTAssertEqual(topCenter.red, 220, "焦点在顶上时该露红色的上半张")
        XCTAssertEqual(topCenter.blue, 40)

        options.focusOverrides = [0: CGPoint(x: 0.5, y: 1)]
        let bottom = try! XCTUnwrap(render(options: options, images: images))
        let bottomCenter = try! XCTUnwrap(pixel(in: bottom, x: bottom.width / 2, y: bottom.height / 2))
        XCTAssertEqual(bottomCenter.red, 40, "焦点在底下时该露蓝色的下半张")
        XCTAssertEqual(bottomCenter.blue, 220)
    }

    // MARK: - 小工具

    private func focusesBySource(_ plan: LayoutPlan) -> [Int: CGPoint] {
        var out: [Int: CGPoint] = [:]
        for layer in plan.layers {
            switch layer {
            case .photo(let source, _, let focus):
                out[source.index] = focus
            case .dimmedPhoto(let source, _, let focus, _):
                out[source.index] = focus
            case .solid, .gradient:
                continue
            }
        }
        return out
    }

    private func render(options: LayoutOptions, images: [CGImage]) -> CGImage? {
        guard let plan = LayoutPlanner.plan(kind: .filmstrip, options: options, sources: images) else {
            return nil
        }
        return LayoutRenderer.render(plan: plan, sources: images)
    }

    private func solid(_ width: Int, _ height: Int) -> CGImage {
        image(width: width, height: height) { context in
            context.setFillColor(LayoutColor(red: 200, green: 100, blue: 50).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func twoTone(width: Int, height: Int) -> CGImage {
        image(width: width, height: height) { context in
            // CGContext 原点在左下：铺满上半部分（视觉上的上面）用 y = height/2 起。
            context.setFillColor(LayoutColor(red: 220, green: 40, blue: 40).cgColor)
            context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
            context.setFillColor(LayoutColor(red: 40, green: 40, blue: 220).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        }
    }

    private func image(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(context)
        return context.makeImage()!
    }

    private func pixel(in image: CGImage, x: Int, y: Int) -> LayoutColor? {
        guard let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        let offset = y * image.bytesPerRow + x * 4
        guard offset + 2 < CFDataGetLength(data) else { return nil }
        return LayoutColor(
            red: Int(bytes[offset]),
            green: Int(bytes[offset + 1]),
            blue: Int(bytes[offset + 2]))
    }
}
