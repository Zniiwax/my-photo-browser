import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

/// 几何期望值全部来自 skill 版的实测输出（`compose.py` 打印的 JSON）：
///
/// - color-block-single：canvas [1080,1440] split 0.45
/// - inset-photo：1600×1067 → canvas [1440,960] inset_px 94
/// - three-band：bands {top 317, middle 202, bottom 921}
/// - filmstrip：gap_px 32 frame_size [1080,458]
final class LayoutTests: XCTestCase {

    // MARK: - 测试用图

    /// 一张纯色图。尺寸会直接影响 `auto` 画布和裁切，所以测试里显式指定。
    private func solidImage(width: Int, height: Int, color: LayoutColor = LayoutColor(red: 200, green: 100, blue: 50)) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func plan(_ kind: LayoutKind, options: LayoutOptions, images: [CGImage]) -> LayoutPlan {
        guard let plan = LayoutPlanner.plan(kind: kind, options: options, sources: images) else {
            XCTFail("规划失败：\(kind)")
            fatalError()
        }
        return plan
    }

    // MARK: - 01 色块 + 单图

    func testColorBlockGeometry() {
        let options = LayoutOptions.defaults(for: .colorBlockSingle)
        options.split == 0.45 ? () : XCTFail("默认 split 应为 0.45")

        let result = plan(.colorBlockSingle, options: options, images: [solidImage(width: 1600, height: 1067)])
        XCTAssertEqual(result.width, 1080)
        XCTAssertEqual(result.height, 1440)
        XCTAssertEqual(result.geometry["block_h"], 648, "round(1440 × 0.45)")
        XCTAssertEqual(result.colors["block_color"]?.hex, "#C86432", "纯色图取色应等于原色")
        XCTAssertEqual(result.sampledColors, ["block_color"])
        XCTAssertEqual(result.layers.count, 2)

        guard case .photo(_, let rect, _) = result.layers[1] else {
            return XCTFail("第二层应该是照片")
        }
        XCTAssertEqual(rect, CGRect(x: 0, y: 648, width: 1080, height: 792))
    }

    func testFixedColorSkipsSampling() {
        var options = LayoutOptions.defaults(for: .colorBlockSingle)
        options.fixedColor = LayoutColor(hex: "#2E4A5A")

        let result = plan(.colorBlockSingle, options: options, images: [solidImage(width: 800, height: 600)])
        XCTAssertEqual(result.colors["block_color"]?.hex, "#2E4A5A")
        XCTAssertTrue(result.sampledColors.isEmpty, "用户指定了颜色就不该标记成自动取色")
    }

    // MARK: - 02 内缩单图

    func testInsetAutoCanvasFollowsLandscapePhoto() {
        let options = LayoutOptions.defaults(for: .insetPhoto)
        let result = plan(.insetPhoto, options: options, images: [solidImage(width: 1600, height: 1067)])

        // 1440 × (1067/1600) = 960.3 → 960
        XCTAssertEqual(result.width, 1440)
        XCTAssertEqual(result.height, 960)
        XCTAssertEqual(result.geometry["inset_px"], 94, "round(1440 × 0.065) = 93.6")

        guard case .photo(_, let rect, _) = result.layers[1] else {
            return XCTFail("第二层应该是照片")
        }
        XCTAssertEqual(rect, CGRect(x: 94, y: 94, width: 1252, height: 772))
    }

    func testInsetAutoCanvasFollowsPortraitPhoto() {
        let options = LayoutOptions.defaults(for: .insetPhoto)
        let result = plan(.insetPhoto, options: options, images: [solidImage(width: 1067, height: 1600)])

        // (1067/1600) × 1440 = 960.3 → 960，长边仍是 1440
        XCTAssertEqual(result.width, 960)
        XCTAssertEqual(result.height, 1440)
        XCTAssertEqual(result.geometry["inset_px"], 62, "round(960 × 0.065) = 62.4")
    }

    func testInsetClampsInsteadOfFailing() {
        var options = LayoutOptions.defaults(for: .insetPhoto)
        options.ratio = .r1x1
        options.inset = 0.49   // 会把照片挤没

        let result = plan(.insetPhoto, options: options, images: [solidImage(width: 1000, height: 1000)])
        XCTAssertEqual(result.geometry["box_w"], 100)
        XCTAssertEqual(result.geometry["box_h"], 100)
        XCTAssertTrue(result.notes.contains(.clampedGeometry))
    }

    // MARK: - 尺寸档

    func testScaleDoublesTheCanvas() {
        var options = LayoutOptions.defaults(for: .colorBlockSingle)
        options.canvasScale = .x2

        let result = plan(.colorBlockSingle, options: options, images: [solidImage(width: 1600, height: 1067)])
        XCTAssertEqual(result.width, 2160)
        XCTAssertEqual(result.height, 2880)
        XCTAssertEqual(result.geometry["block_h"], 1296, "色块高度跟着画布一起翻倍")

        guard case .photo(_, let rect, _) = result.layers[1] else {
            return XCTFail("第二层应该是照片")
        }
        XCTAssertEqual(rect, CGRect(x: 0, y: 1296, width: 2160, height: 1584))
    }

    func testScaleAppliesToEveryRatioAndExplicitCanvas() {
        for ratio in LayoutOptions.Ratio.allCases where ratio != .auto {
            var options = LayoutOptions()
            options.ratio = ratio
            options.canvasScale = .x2
            let base = ratio.pixelSize!
            let image = solidImage(width: 1200, height: 900)

            let size = LayoutPlanner.canvasSize(options: options, photo: image)
            XCTAssertEqual(size.width, base.width * 2, "\(ratio.rawValue) 宽度")
            XCTAssertEqual(size.height, base.height * 2, "\(ratio.rawValue) 高度")
        }

        // 显式指定的画布也会被档位放大。
        var options = LayoutOptions()
        options.canvas = CGSize(width: 500, height: 700)
        options.canvasScale = .x2
        let size = LayoutPlanner.canvasSize(options: options, photo: solidImage(width: 800, height: 600))
        XCTAssertEqual(size, CGSize(width: 1000, height: 1400))
    }

    func testAutoCanvasAlsoScales() {
        var options = LayoutOptions.defaults(for: .insetPhoto)
        options.canvasScale = .x2
        let result = plan(.insetPhoto, options: options, images: [solidImage(width: 1600, height: 1067)])

        // auto 本来是 1440×960，2x 之后是 2880×1920，留白也按比例走。
        XCTAssertEqual(result.width, 2880)
        XCTAssertEqual(result.height, 1920)
        XCTAssertEqual(result.geometry["inset_px"], 187, "round(2880 × 0.065) = 187.2")
    }

    // MARK: - 04 三段式

    /// 色带拉到 0 = 不要这条带子，小图条和大图直接相接（中间不留缝、也不留残影）。
    func testThreeBandZeroBandLeavesNoGap() {
        var options = LayoutOptions.defaults(for: .threeBand)
        options.midRatio = 0
        let images = (0..<4).map { _ in solidImage(width: 1600, height: 1067) }
        let result = plan(.threeBand, options: options, images: images)

        XCTAssertEqual(result.geometry["mid_h"], 0)
        XCTAssertEqual(result.geometry["bottom_h"], 1440 - 317, "省下来的高度全给大图")
        guard case .solid(let bandRect, _) = result.layers[3] else {
            return XCTFail("第四层应该是色带")
        }
        XCTAssertEqual(bandRect.height, 0, "色带高度为 0")
        guard case .photo(_, let bigRect, _) = result.layers[4] else {
            return XCTFail("第五层应该是大图")
        }
        XCTAssertEqual(bigRect.minY, 317, "大图紧贴小图条下沿，中间没有缝")
    }

    func testThreeBandGeometry() {
        var options = LayoutOptions.defaults(for: .threeBand)
        options.fixedColor = LayoutColor(hex: "#6E7A70")

        let images = (0..<4).map { _ in solidImage(width: 1600, height: 1067) }
        let result = plan(.threeBand, options: options, images: images)

        XCTAssertEqual(result.width, 1080)
        XCTAssertEqual(result.height, 1440)
        XCTAssertEqual(result.geometry["top_h"], 317, "round(1440 × 0.22) = 316.8")
        XCTAssertEqual(result.geometry["mid_h"], 202, "round(1440 × 0.14) = 201.6")
        XCTAssertEqual(result.geometry["bottom_h"], 921, "1440 − 317 − 202")

        // 底部一栏比前两栏宽 0px（1080 能被 3 整除），但第 3 栏是「剩下的宽度」。
        XCTAssertEqual(result.geometry["cell_w"], 360)

        // 小图条三张 + 色带 + 大图 = 5 层
        XCTAssertEqual(result.layers.count, 5)
        guard case .solid(let bandRect, _) = result.layers[3] else {
            return XCTFail("第四层应该是色带")
        }
        XCTAssertEqual(bandRect, CGRect(x: 0, y: 317, width: 1080, height: 202))
        XCTAssertFalse(result.notes.contains(.stripSplitFromSinglePhoto), "给够 4 张就不该走兜底")
    }

    func testThreeBandSplitsBigPhotoWhenStripIsShort() {
        let options = LayoutOptions.defaults(for: .threeBand)
        let result = plan(.threeBand, options: options, images: [solidImage(width: 1500, height: 1000)])

        XCTAssertTrue(result.notes.contains(.stripSplitFromSinglePhoto))
        // 1500 // 3 = 500
        let stripSources = result.layers.prefix(3).compactMap { layer -> PhotoSource? in
            guard case .photo(let source, _, _) = layer else { return nil }
            return source
        }
        XCTAssertEqual(stripSources.count, 3)
        XCTAssertEqual(stripSources[0].crop, CGRect(x: 0, y: 0, width: 500, height: 1000))
        XCTAssertEqual(stripSources[2].crop, CGRect(x: 1000, y: 0, width: 500, height: 1000))
    }

    // MARK: - 05 胶片条

    func testFilmstripGeometry() {
        let options = LayoutOptions.defaults(for: .filmstrip)
        let images = (0..<3).map { _ in solidImage(width: 1600, height: 1067) }
        let result = plan(.filmstrip, options: options, images: images)

        XCTAssertEqual(result.width, 1080)
        XCTAssertEqual(result.height, 1440)
        XCTAssertEqual(result.geometry["gap_px"], 32, "round(1440 × 0.022) = 31.68")
        XCTAssertEqual(result.geometry["frame_h"], 458, "(1440 − 2×32) // 3 = 458")

        let photoRects = result.layers.compactMap { layer -> CGRect? in
            guard case .photo(_, let rect, _) = layer else { return nil }
            return rect
        }
        XCTAssertEqual(photoRects, [
            CGRect(x: 0, y: 0, width: 1080, height: 458),
            CGRect(x: 0, y: 490, width: 1080, height: 458),
            CGRect(x: 0, y: 980, width: 1080, height: 458)
        ])
        XCTAssertFalse(result.notes.contains(.framesReused))
    }

    func testFilmstripReusesFramesWhenShort() {
        let options = LayoutOptions.defaults(for: .filmstrip)
        let result = plan(.filmstrip, options: options, images: [solidImage(width: 800, height: 600)])

        XCTAssertTrue(result.notes.contains(.framesReused))
        XCTAssertEqual(result.sourceIndices, [0, 0, 0], "一张照片会被三条复用")
    }

    // MARK: - 03 散落拼贴

    func testScatterDerivesTilesFromSinglePhoto() {
        let options = LayoutOptions.defaults(for: .scatterCollage)
        let result = plan(.scatterCollage, options: options, images: [solidImage(width: 1600, height: 1067)])

        XCTAssertTrue(result.notes.contains(.tilesDerivedFromSinglePhoto))
        XCTAssertEqual(result.geometry["tiles"], 6, "单张时从这张里截 6 块")
        XCTAssertEqual(result.tileRects.count, 6)
        XCTAssertTrue(result.sourceIndices.allSatisfy { $0 == 0 })
    }

    func testScatterUsesExtraPhotosAsTiles() {
        let options = LayoutOptions.defaults(for: .scatterCollage)
        let images = (0..<4).map { _ in solidImage(width: 1600, height: 1067) }
        let result = plan(.scatterCollage, options: options, images: images)

        XCTAssertFalse(result.notes.contains(.tilesDerivedFromSinglePhoto))
        XCTAssertEqual(result.geometry["tiles"], 3, "1 张底图 + 3 张小图")
        XCTAssertEqual(result.sourceIndices, [1, 2, 3], "底图是第 1 张，小图从第 2 张开始")
    }

    /// 一格一张照片：张数不够时按实际张数摆，不靠循环复用凑满。
    func testScatterTileCountIsClampedToAvailablePhotos() {
        var options = LayoutOptions.defaults(for: .scatterCollage)
        options.tiles = 99
        let images = (0..<3).map { _ in solidImage(width: 800, height: 600) }
        let result = plan(.scatterCollage, options: options, images: images)

        XCTAssertEqual(result.geometry["tiles"], 2, "3 张 = 底图 + 2 格，不凑到 6")
        XCTAssertEqual(result.sourceIndices, [1, 2], "两格各用一张，不重复")

        let many = (0..<9).map { _ in solidImage(width: 800, height: 600) }
        let capped = plan(.scatterCollage, options: options, images: many)
        XCTAssertEqual(capped.geometry["tiles"], 6, "再多也最多 6 格")
    }

    /// 摆放结果的结构不变量。同一 seed 必须完全可复现。
    func testScatterPlanInvariants() {
        let margin = 0.045
        let canvasAspect: CGFloat = 1080 / 1440
        let samples: [CGFloat] = [0.55, 1.6, 0.8, 1.2, 1.0, 0.67]
        for count in 2...6 {
            for seed in [1, 7, 42, 1234] {
                let aspects = Array(samples.prefix(count))
                let boxes = LayoutPlanner.planTiles(
                    aspects: aspects,
                    canvasAspect: canvasAspect,
                    seed: seed,
                    gap: 0.06,
                    margin: margin)
                let label = "count=\(count) seed=\(seed)"

                XCTAssertEqual(boxes.count, count, label)
                for (index, box) in boxes.enumerated() {
                    XCTAssertGreaterThan(box.width, 0, label)
                    XCTAssertGreaterThan(box.height, 0, label)
                    XCTAssertGreaterThanOrEqual(box.minX, margin - 1e-9, "\(label) 左边越界")
                    XCTAssertGreaterThanOrEqual(box.minY, margin - 1e-9, "\(label) 上边越界")
                    XCTAssertLessThanOrEqual(box.maxX, 1 - margin + 1e-9, "\(label) 右边越界")
                    XCTAssertLessThanOrEqual(box.maxY, 1 - margin + 1e-9, "\(label) 下边越界")
                    XCTAssertEqual(
                        box.width * canvasAspect / box.height,
                        aspects[index],
                        accuracy: 0.001,
                        "\(label) 第 \(index) 格必须保持源图比例")
                }
            }
        }
    }

    func testScatterIsDeterministicPerSeed() {
        let aspects: [CGFloat] = [0.7, 1.5, 1.0, 0.6]
        let first = LayoutPlanner.planTiles(
            aspects: aspects, canvasAspect: 0.75, seed: 7, gap: 0.06, margin: 0.045)
        let second = LayoutPlanner.planTiles(
            aspects: aspects, canvasAspect: 0.75, seed: 7, gap: 0.06, margin: 0.045)
        XCTAssertEqual(first, second, "同一个 seed 必须摆出同一版")

        let other = LayoutPlanner.planTiles(
            aspects: aspects, canvasAspect: 0.75, seed: 8, gap: 0.06, margin: 0.045)
        XCTAssertNotEqual(first, other, "换 seed 应该换一版")
    }

    func testScatterUsesEachPhotoAspect() {
        let aspects: [CGFloat] = [0.55, 1.6, 1.0, 0.75]
        let boxes = LayoutPlanner.planTiles(
            aspects: aspects, canvasAspect: 0.75, seed: 7, gap: 0.06, margin: 0.045)
        XCTAssertEqual(boxes.count, aspects.count)
        for (index, box) in boxes.enumerated() {
            XCTAssertEqual(
                box.width * 0.75 / box.height,
                aspects[index],
                accuracy: 0.001,
                "第 \(index) 张不能被塞进任意固定槽位")
        }
    }

    // MARK: - 输入规则

    func testInputRules() {
        XCTAssertTrue(LayoutKind.colorBlockSingle.inputRule.perInput, "单图排版是 1:1，多选等于批量")
        XCTAssertTrue(LayoutKind.insetPhoto.inputRule.perInput)
        XCTAssertFalse(LayoutKind.scatterCollage.inputRule.perInput, "拼贴是 N:1")
        XCTAssertFalse(LayoutKind.threeBand.inputRule.perInput)
        XCTAssertFalse(LayoutKind.filmstrip.inputRule.perInput)

        // 界面的下限是「合理使用的下限」，不是引擎的能力边界。
        XCTAssertEqual(LayoutKind.colorBlockSingle.inputRule.minimum, 1)
        XCTAssertEqual(LayoutKind.insetPhoto.inputRule.minimum, 1)
        XCTAssertEqual(LayoutKind.scatterCollage.inputRule.minimum, 2, "1 张底图 + 最少 1 张小图")
        XCTAssertEqual(LayoutKind.threeBand.inputRule.minimum, 4, "1 张大图 + 正好 3 张小图条")
        XCTAssertEqual(LayoutKind.filmstrip.inputRule.minimum, 2, "2 张起；不够条数时循环复用")

        XCTAssertEqual(LayoutKind.scatterCollage.inputRule.maximum, 7)
        XCTAssertEqual(LayoutKind.threeBand.inputRule.maximum, 4)
    }

    func testShortfallAndSelectability() {
        let collage = LayoutKind.scatterCollage.inputRule
        XCTAssertFalse(collage.canSelect(count: 1))
        XCTAssertTrue(collage.canSelect(count: 2), "底图 + 1 张小图就能排")
        XCTAssertTrue(collage.canSelect(count: 3))
        XCTAssertEqual(collage.shortfall(count: 1), 1)
        XCTAssertEqual(collage.shortfall(count: 3), 0)

        let filmstrip = LayoutKind.filmstrip.inputRule
        XCTAssertFalse(filmstrip.canSelect(count: 1))
        XCTAssertTrue(filmstrip.canSelect(count: 2))
        XCTAssertEqual(filmstrip.shortfall(count: 1), 1)

        // 1:1 排版选一张就够。
        XCTAssertTrue(LayoutKind.colorBlockSingle.inputRule.canSelect(count: 1))
        XCTAssertFalse(LayoutKind.colorBlockSingle.inputRule.canSelect(count: 0))
    }

    /// 界面的下限不影响引擎：各排版都还有兜底方案，单张也能规划出来。
    func testEngineStillPlansWithSingleSource() {
        for kind in LayoutKind.allCases {
            let plan = LayoutPlanner.plan(
                kind: kind,
                options: LayoutOptions.defaults(for: kind),
                sources: [solidImage(width: 800, height: 600)])
            XCTAssertNotNil(plan, "\(kind) 单张也应该能出图（走兜底）")
        }
    }

    func testPlanReturnsNilBelowMinimum() {
        let options = LayoutOptions.defaults(for: .scatterCollage)
        XCTAssertNil(LayoutPlanner.plan(kind: .scatterCollage, options: options, sources: []))
    }

    func testNotesCoverBelowRecommendedAndTruncation() {
        let options = LayoutOptions.defaults(for: .threeBand)
        let images = (0..<6).map { _ in solidImage(width: 800, height: 600) }
        let result = plan(.threeBand, options: options, images: images)

        XCTAssertTrue(result.notes.contains(.belowRecommended(selected: 6, recommended: 4)) == false,
                      "6 张高于推荐值，不该提示")
        XCTAssertTrue(result.notes.contains(.truncated(used: 4, ignored: 2)))

        let few = LayoutPlanner.plan(
            kind: .threeBand,
            options: options,
            sources: [solidImage(width: 800, height: 600)])
        XCTAssertTrue(few?.notes.contains(.belowRecommended(selected: 1, recommended: 4)) ?? false)
    }

    // MARK: - 渲染与导出

    func testRenderProducesCanvasSizedImage() {
        for kind in LayoutKind.allCases {
            let options = LayoutOptions.defaults(for: kind)
            let images = (0..<4).map { _ in solidImage(width: 1200, height: 800) }
            let plan = plan(kind, options: options, images: images)
            guard let image = LayoutRenderer.render(plan: plan, sources: images) else {
                return XCTFail("渲染失败：\(kind)")
            }
            XCTAssertEqual(image.width, plan.width, "\(kind) 宽度不符")
            XCTAssertEqual(image.height, plan.height, "\(kind) 高度不符")
        }
    }

    func testRenderUsesPhotoNotBlackFiller() {
        // 内缩单图：底色是取色，中间是照片，两者都不该是黑的。
        var options = LayoutOptions.defaults(for: .insetPhoto)
        options.ratio = .r1x1
        options.inset = 0.1
        let images = [solidImage(width: 1000, height: 1000, color: LayoutColor(red: 220, green: 40, blue: 40))]

        let plan = plan(.insetPhoto, options: options, images: images)
        let image = LayoutRenderer.render(plan: plan, sources: images)
        let center = try? XCTUnwrap(pixel(in: XCTUnwrap(image), x: 540, y: 540))

        XCTAssertEqual(center?.red, 220)
        XCTAssertEqual(center?.green, 40)
        XCTAssertEqual(center?.blue, 40)
    }

    func testExportNaming() {
        let date = Date(timeIntervalSince1970: 0)
        let name = ExportNaming.fileName(
            name: "散落拼贴", date: date,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(name, "1970-01-01 080000 散落拼贴.png")

        let indexed = ExportNaming.fileName(
            name: "色块 + 单图", date: date, index: 3,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(indexed, "1970-01-01 080000 色块 + 单图-3.png")

        // 1:1 批量：带上源图名（去掉扩展名），不再用序号 —— 序号看不出是哪张照片。
        let sourced = ExportNaming.fileName(
            name: "色块 + 单图", date: date, sourceName: "IMG_3705.JPG",
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(sourced, "1970-01-01 080000 色块 + 单图 IMG_3705.png")

        // 源图名里的非法字符也要清掉。
        let messy = ExportNaming.fileName(
            name: "相框", date: date, sourceName: "a/b:C.png",
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(messy, "1970-01-01 080000 相框 a-b-C.png")

        XCTAssertEqual(ExportNaming.sanitize("a/b:c"), "a-b-c")
        XCTAssertEqual(ExportNaming.sanitize("   "), "排版")
    }

    func testJPEGDataIsValid() throws {
        let image = solidImage(width: 40, height: 24)
        let data = try XCTUnwrap(LayoutExporter.jpegData(image))
        XCTAssertGreaterThan(data.count, 8)

        // JPEG 魔数：FF D8 … FF D9
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(Array(data.suffix(2)), [0xFF, 0xD9])

        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 24)
    }

    func testJPEGFileNameUsesJPGExtension() {
        let date = Date(timeIntervalSince1970: 0)
        let name = ExportNaming.fileName(
            name: "横竖混拼", date: date, format: .jpg,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        XCTAssertEqual(name, "1970-01-01 080000 横竖混拼.jpg")
    }

    func testExportProductDetection() {
        // 认得出自己的成品：两种格式、带序号、带源图名。
        XCTAssertTrue(ExportNaming.isExportProduct("2026-09-27 143022 散落拼贴.png"))
        XCTAssertTrue(ExportNaming.isExportProduct("2026-09-27 143022 横竖混拼.jpg"))
        XCTAssertTrue(ExportNaming.isExportProduct("2026-09-27 143022 色块 + 单图-3.png"))
        XCTAssertTrue(ExportNaming.isExportProduct("2026-09-27 143022 色块 + 单图 IMG_3705.jpg"))
        XCTAssertTrue(ExportNaming.isExportProduct("2026-09-27 143022 相框.PNG"))

        // 不误伤用户的原图。
        XCTAssertFalse(ExportNaming.isExportProduct("IMG_3705.JPG"))
        XCTAssertFalse(ExportNaming.isExportProduct("DSC0001.ARW"))
        XCTAssertFalse(ExportNaming.isExportProduct("2026-09-27 143022 随手拍.heic"))
        XCTAssertFalse(ExportNaming.isExportProduct("2026-09-27 14302 少了位.png"))
        XCTAssertFalse(ExportNaming.isExportProduct("2026/09/27 143022 散落拼贴.png"))
        XCTAssertFalse(ExportNaming.isExportProduct("散落拼贴.png"))
    }

    func testWriteRespectsFormat() throws {
        let directory = try TestSupport.makeTempDirectory(name: "fmt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = solidImage(width: 32, height: 32)
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        let jpg = try LayoutExporter.write(
            image, into: directory, name: "横竖混拼", format: .jpg, date: date)
        XCTAssertEqual(jpg.pathExtension, "jpg")
        XCTAssertEqual(Array(try Data(contentsOf: jpg).prefix(2)), [0xFF, 0xD8])

        let png = try LayoutExporter.write(
            image, into: directory, name: "横竖混拼", format: .png, date: date)
        XCTAssertEqual(png.pathExtension, "png")
        XCTAssertEqual(Array(try Data(contentsOf: png).prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testDefaultExportDirectorySitsUnderDownloads() {
        let suggested = ExportDirectory.suggested
        XCTAssertEqual(suggested.lastPathComponent, "PhotoBrowser 导出")
        XCTAssertEqual(suggested.deletingLastPathComponent().lastPathComponent, "Downloads")
    }

    func testExportDoesNotOverwrite() throws {
        let directory = try TestSupport.makeTempDirectory(name: "export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let image = solidImage(width: 64, height: 64)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try LayoutExporter.write(image, into: directory, name: "胶片条", date: date)
        let second = try LayoutExporter.write(image, into: directory, name: "胶片条", date: date)

        XCTAssertNotEqual(first, second, "同名不该覆盖")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(second.lastPathComponent.contains("-2"))
    }

    // MARK: - 「在访达中显示」

    func testRevealSelectsSingleExistingFile() throws {
        let directory = try TestSupport.makeTempDirectory(name: "reveal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("a.png")
        try Data("x".utf8).write(to: file)

        XCTAssertEqual(
            ExportReveal.target(files: [file], directory: directory),
            .selectFile(file))
    }

    func testRevealOpensDirectoryForBatchExport() throws {
        let directory = try TestSupport.makeTempDirectory(name: "reveal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ["a.png", "b.png"].map { directory.appendingPathComponent($0) }
        for file in files { try Data("x".utf8).write(to: file) }

        // 批量导出时选中最后一个文件没有意义，打开目录更合理。
        XCTAssertEqual(
            ExportReveal.target(files: files, directory: directory),
            .openDirectory(directory))
    }

    func testRevealFallsBackToDirectoryWhenFileIsGone() throws {
        let directory = try TestSupport.makeTempDirectory(name: "reveal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = directory.appendingPathComponent("deleted.png")

        XCTAssertEqual(
            ExportReveal.target(files: [missing], directory: directory),
            .openDirectory(directory))
    }

    /// 这是实际踩到的坑：文件被清理掉之后，直接把不存在的路径丢给 Finder，
    /// 它会静默打开某个上级目录（实测跳到了「图片」）。所以这里必须报 missing。
    func testRevealReportsMissingWhenNothingExists() {
        let gone = URL(fileURLWithPath: "/tmp/PhotoBrowserRevealGone-\(UUID().uuidString)")
        let directory = gone.appendingPathComponent("导出")

        XCTAssertEqual(
            ExportReveal.target(files: [directory.appendingPathComponent("a.png")], directory: directory),
            .missing(directory.path))
    }

    func testPNGDataIsValid() throws {
        let image = solidImage(width: 40, height: 24)
        let data = try XCTUnwrap(LayoutExporter.pngData(image))
        XCTAssertGreaterThan(data.count, 8)

        // PNG 魔数
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        // IHDR 的颜色类型在偏移 25：2 = 真彩色（RGB，无 alpha），6 = 带 alpha。
        // 成品全是实色，导出不该带 alpha 通道。
        XCTAssertEqual(data[25], 2, "导出的 PNG 应该是无 alpha 的真彩色")

        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 24)
        XCTAssertEqual(decoded.alphaInfo, .noneSkipLast)
    }

    // MARK: - 取色

    func testCoverPlacementMatchesTheRendererMath() {
        // 1600×1067 铺进 1080×792：靠高度撑满，左右各裁掉 54。
        let placement = CoverCrop.placement(
            sourceSize: CGSize(width: 1600, height: 1067),
            in: CGRect(x: 0, y: 648, width: 1080, height: 792),
            focus: CGPoint(x: 0.5, y: 0.5))
        let unwrapped = try? XCTUnwrap(placement)
        XCTAssertEqual(unwrapped?.scale ?? 0, 792.0 / 1067.0, accuracy: 1e-9)
        XCTAssertEqual(unwrapped?.drawRect ?? .zero, CGRect(x: -54, y: 648, width: 1188, height: 792))
    }

    func testCoverSourcePointRoundTripsThroughTheMiddle() {
        let rect = CGRect(x: 0, y: 648, width: 1080, height: 792)
        let source = CGSize(width: 1600, height: 1067)
        let point = CoverCrop.sourcePoint(
            forCanvasPoint: CGPoint(x: 540, y: 648 + 396),
            sourceSize: source,
            in: rect,
            focus: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(point?.x ?? -1, 0.5, accuracy: 0.002)
        XCTAssertEqual(point?.y ?? -1, 0.5, accuracy: 0.002)
    }

    func testCoverSourcePointRejectsPointsOutsideTheRect() {
        XCTAssertNil(CoverCrop.sourcePoint(
            forCanvasPoint: CGPoint(x: 540, y: 100),   // 落在上面的色块里
            sourceSize: CGSize(width: 1600, height: 1067),
            in: CGRect(x: 0, y: 648, width: 1080, height: 792),
            focus: CGPoint(x: 0.5, y: 0.5)))
    }

    func testColorSampleRegionFromACanvasPoint() {
        let options = LayoutOptions.defaults(for: .colorBlockSingle)
        let result = plan(.colorBlockSingle, options: options, images: [solidImage(width: 1600, height: 1067)])

        // 点在照片正中 → 取色区域以 (0.5, 0.5) 为中心
        let middle = result.colorSampleRegion(
            atCanvasPoint: CGPoint(x: 540, y: 648 + 396),
            sourceSizes: [CGSize(width: 1600, height: 1067)])
        XCTAssertEqual(middle?.midX ?? -1, 0.5, accuracy: 0.005)
        XCTAssertEqual(middle?.midY ?? -1, 0.5, accuracy: 0.005)
        XCTAssertEqual(middle?.width ?? 0, 0.08, accuracy: 1e-9)

        // 点在左上角的色块里 → 不是照片，取不了
        XCTAssertNil(result.colorSampleRegion(
            atCanvasPoint: CGPoint(x: 540, y: 100),
            sourceSizes: [CGSize(width: 1600, height: 1067)]))

        // 没有可取样图层的排版（胶片条的条缝是固定色）也没有取色层
        let strip = plan(
            .filmstrip,
            options: LayoutOptions.defaults(for: .filmstrip),
            images: (0..<3).map { _ in solidImage(width: 800, height: 600) })
        XCTAssertNil(strip.colorSourceLayerIndex)
    }

    func testColorSampleRegionClampsAtTheEdges() {
        // 用内缩单图：auto 画布 = 1440×1440，正方形素材不会产生裁切，
        // 所以可见边缘正好对应源图边缘，能验到夹取。
        let result = plan(
            .insetPhoto,
            options: LayoutOptions.defaults(for: .insetPhoto),
            images: [solidImage(width: 1000, height: 1000)])
        let sizes = [CGSize(width: 1000, height: 1000)]
        let box = result.layers[1]
        guard case .photo(_, let rect, _) = box else {
            return XCTFail("第二层应该是照片")
        }
        XCTAssertEqual(rect, CGRect(x: 94, y: 94, width: 1252, height: 1252))

        // 贴着照片左上角点：区域被推回源图内，不会越界
        let corner = result.colorSampleRegion(
            atCanvasPoint: CGPoint(x: rect.minX + 0.5, y: rect.minY + 0.5),
            sourceSizes: sizes)
        XCTAssertEqual(corner?.minX ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(corner?.minY ?? -1, 0, accuracy: 1e-9)

        // 右下角同理
        let far = result.colorSampleRegion(
            atCanvasPoint: CGPoint(x: rect.maxX - 0.5, y: rect.maxY - 0.5),
            sourceSizes: sizes)
        XCTAssertEqual(far?.maxX ?? -1, 1, accuracy: 1e-9)
        XCTAssertEqual(far?.maxY ?? -1, 1, accuracy: 1e-9)
    }

    func testSampledColorFlagPerLayout() {
        XCTAssertTrue(LayoutKind.colorBlockSingle.usesSampledColor)
        XCTAssertTrue(LayoutKind.insetPhoto.usesSampledColor)
        XCTAssertTrue(LayoutKind.threeBand.usesSampledColor)
        XCTAssertFalse(LayoutKind.scatterCollage.usesSampledColor)
        XCTAssertFalse(LayoutKind.filmstrip.usesSampledColor)
    }

    func testAdjustedColorKeepsHueButChangesValue() {
        let base = LayoutColor(red: 187, green: 79, blue: 158)
        let lighter = base.adjusted(valueScale: 1.35)
        let darker = base.adjusted(valueScale: 0.7)

        // 变亮 / 变暗不该改色相：红减蓝的符号应该保持
        XCTAssertGreaterThan(lighter.red, base.red)
        XCTAssertLessThan(darker.red, base.red)
        XCTAssertGreaterThan(lighter.red, lighter.blue)
        XCTAssertGreaterThan(darker.red, darker.blue)

        // 去饱和后三通道接近
        let gray = base.adjusted(saturate: 0)
        XCTAssertLessThanOrEqual(abs(gray.red - gray.green), 2)
        XCTAssertLessThanOrEqual(abs(gray.green - gray.blue), 2)
    }

    func testSamplerReturnsSolidColor() {
        let color = BlockColorSampler.sample(solidImage(width: 400, height: 300, color: LayoutColor(red: 200, green: 100, blue: 50)))
        XCTAssertEqual(color, LayoutColor(red: 200, green: 100, blue: 50))
    }

    func testSamplerIgnoresDeadBlackBorder() {
        // 七成黑边 + 三成红：黑的部分会被丢掉，取到红。
        let image = image(width: 300, height: 300) { context in
            context.setFillColor(LayoutColor.black.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
            context.setFillColor(LayoutColor(red: 220, green: 30, blue: 30).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 90))
        }
        let color = BlockColorSampler.sample(image)
        XCTAssertEqual(color.red, 220)
        XCTAssertLessThan(color.green, 60)
        XCTAssertLessThan(color.blue, 60)
    }

    func testSamplerHonoursRegion() {
        // 上半蓝、下半黄。CGContext 原点在左下，所以 y 大的是上半。
        let blue = LayoutColor(red: 20, green: 40, blue: 220)
        let yellow = LayoutColor(red: 230, green: 210, blue: 20)
        let image = image(width: 300, height: 300) { context in
            context.setFillColor(blue.cgColor)
            context.fill(CGRect(x: 0, y: 150, width: 300, height: 150))
            context.setFillColor(yellow.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 150))
        }

        // region 是相对坐标、原点在左上角。
        let top = BlockColorSampler.sample(image, region: CGRect(x: 0, y: 0, width: 1, height: 0.5))
        XCTAssertGreaterThan(top.blue, top.red, "上半应取到蓝色")

        let bottom = BlockColorSampler.sample(image, region: CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
        XCTAssertGreaterThan(bottom.red, bottom.blue, "下半应取到黄色")
    }

    func testSamplerSaturateZeroGivesGray() {
        let image = solidImage(width: 200, height: 200, color: LayoutColor(red: 220, green: 60, blue: 30))
        let gray = BlockColorSampler.sample(image, saturate: 0)
        // 饱和度归零后应该只剩明度，三通道接近。
        XCTAssertLessThanOrEqual(abs(gray.red - gray.green), 2)
        XCTAssertLessThanOrEqual(abs(gray.green - gray.blue), 2)
    }

    func testHexParsing() {
        XCTAssertEqual(LayoutColor(hex: "#BB4F9E"), LayoutColor(red: 187, green: 79, blue: 158))
        XCTAssertEqual(LayoutColor(hex: "bb4f9e"), LayoutColor(red: 187, green: 79, blue: 158))
        XCTAssertEqual(LayoutColor(hex: "#f0a"), LayoutColor(red: 255, green: 0, blue: 170))
        XCTAssertNil(LayoutColor(hex: "#12345"))
        XCTAssertNil(LayoutColor(hex: "xyz"))
        XCTAssertEqual(LayoutColor(red: 187, green: 79, blue: 158).hex, "#BB4F9E")
    }

    // MARK: - 小工具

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
        return LayoutColor(red: Int(bytes[offset]), green: Int(bytes[offset + 1]), blue: Int(bytes[offset + 2]))
    }
}
