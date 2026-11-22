import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 胶片条的条缝可以是 0 —— 照片直接相接，中间不留暗色缝。
final class FilmstripSeamTests: XCTestCase {

    func testZeroSeamMakesSegmentsTouch() throws {
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.seamRatio = 0
        let images = (0..<3).map { _ in solid(1200, 800) }
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .filmstrip, options: options, sources: images))

        XCTAssertEqual(plan.geometry["gap_px"] ?? -1, 0, "条缝宽度该是 0")
        var strips: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { strips.append(rect) }
        }
        XCTAssertEqual(strips.count, 3)
        for (previous, next) in zip(strips, strips.dropFirst()) {
            XCTAssertEqual(previous.maxY, next.minY, accuracy: 0.001, "条与条之间不该有缝")
        }
    }

    /// 缝是 0 时每条的高度就是画布高度除以条数。
    func testZeroSeamFillsTheWholeCanvas() throws {
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.seamRatio = 0
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .filmstrip, options: options,
                               sources: (0..<3).map { _ in solid(1200, 800) }))
        var strips: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { strips.append(rect) }
        }
        for strip in strips {
            XCTAssertEqual(strip.height, CGFloat(plan.height) / 3, accuracy: 1)
        }
        XCTAssertEqual(strips.last?.maxY ?? -1, CGFloat(plan.height), accuracy: 1)
    }

    /// 缝大于 0 时条与条之间确实留出空隙（0% 不是唯一能用的值）。
    func testPositiveSeamStillSeparates() throws {
        var options = LayoutOptions.defaults(for: .filmstrip)
        options.seamRatio = 0.03
        let plan = try XCTUnwrap(
            LayoutPlanner.plan(kind: .filmstrip, options: options,
                               sources: (0..<3).map { _ in solid(1200, 800) }))
        var strips: [CGRect] = []
        for layer in plan.layers {
            if case let .photo(_, rect, _) = layer { strips.append(rect) }
        }
        let gap = strips[1].minY - strips[0].maxY
        XCTAssertGreaterThan(gap, 0)
    }

    private func solid(_ width: Int, _ height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor(red: 180, green: 60, blue: 90).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }
}
