import XCTest
import CoreGraphics
@testable import PhotoBrowserCore

final class FrameTests: XCTestCase {

    private let sony = FrameInfo(
        cameraMake: "SONY",
        cameraModel: "ILCE-7M4",
        lensModel: "FE 24-70mm F2.8 GM II",
        focalLength: 24,
        focalLength35: 36,
        aperture: 2.8,
        exposureTime: 1.0 / 500,
        iso: 125)

    private func solidImage(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor(red: 120, green: 140, blue: 160).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    // MARK: - 占位符

    func testTokenResolution() {
        XCTAssertEqual(FrameToken.resolve("{camera_model}", info: sony), "SONY ILCE-7M4")
        XCTAssertEqual(FrameToken.resolve("{lens_model}", info: sony), "FE 24-70mm F2.8 GM II")
        XCTAssertEqual(FrameToken.resolve("{focal}", info: sony), "24mm (36mm)")
        XCTAssertEqual(FrameToken.resolve("{aperture}", info: sony), "f/2.8")
        XCTAssertEqual(FrameToken.resolve("{shutter}", info: sony), "1/500")
        XCTAssertEqual(FrameToken.resolve("{iso}", info: sony), "ISO 125")
        XCTAssertEqual(FrameToken.resolve("{camera_brand}", info: sony), "SONY")
    }

    func testCameraTextDeDuplicatesMakeAndModel() {
        // 很多机型的 make 已经含在 model 里，不该出现「NIKON NIKON Z 8」
        let info = FrameInfo(cameraMake: "NIKON CORPORATION", cameraModel: "NIKON Z 8")
        XCTAssertEqual(info.cameraText, "NIKON CORPORATION NIKON Z 8")
        // 品牌名会去掉公司后缀
        XCTAssertEqual(info.brandText, "NIKON")

        let duplicate = FrameInfo(cameraMake: "SONY", cameraModel: "SONY")
        XCTAssertEqual(duplicate.cameraText, "SONY")
    }

    /// 取不到值的占位符会让**整行**消失，而不是留下 `{lens_model}` 这种字面量。
    func testMissingTokenDropsTheWholeLine() {
        let withoutLens = FrameInfo(cameraMake: "RICOH", cameraModel: "GR III")
        XCTAssertNil(FrameToken.resolve("{lens_model}", info: withoutLens))
        XCTAssertNil(FrameToken.resolve("{lens_model} · {camera_model}", info: withoutLens))
        XCTAssertEqual(FrameToken.resolve("{camera_model}", info: withoutLens), "RICOH GR III")
    }

    func testExifLineFormatting() {
        let fields: [FrameExifField] = [.aperture, .shutter, .iso]
        XCTAssertEqual(
            FrameToken.resolveExif(fields, info: sony, labeled: false),
            "f/2.8   |   1/500   |   125")
        XCTAssertEqual(
            FrameToken.resolveExif(fields, info: sony, labeled: true),
            "Aperture | f/2.8      Shutter | 1/500      ISO | 125")
        // 全都取不到时整行消失
        XCTAssertNil(FrameToken.resolveExif(fields, info: FrameInfo(), labeled: false))
    }

    // MARK: - 几何

    func testCanvasIsPhotoPlusPadding() {
        // 1600×1067 → 参考长度 = 1067 × 1.5 = 1600.5；下留白 = 0.122 × 1600.5 ≈ 195
        let composition = FrameComposer.compose(
            template: .barID, info: sony, photoWidth: 1600, photoHeight: 1067)

        XCTAssertEqual(composition.canvasSize, CGSize(width: 1600, height: 1262))
        XCTAssertEqual(composition.photoRect, CGRect(x: 0, y: 0, width: 1600, height: 1067))
        XCTAssertEqual(composition.background, LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF))
    }

    func testMarginScaleScalesThePadding() {
        let wide = FrameComposer.compose(
            template: .barID, info: sony,
            photoWidth: 1600, photoHeight: 1067, marginScale: 1.5)
        // 195 × 1.5 ≈ 293
        XCTAssertEqual(wide.canvasSize.height, 1360)
        XCTAssertEqual(wide.photoRect.width, 1600, "照片本身不变，只有留白跟着变")
    }

    func testAnchorPlacesLineInTheBottomBand() {
        let composition = FrameComposer.compose(
            template: .barID, info: sony, photoWidth: 1600, photoHeight: 1067)
        // 下留白这一条带：bandTop = 1067，bandHeight = 195，居中 → 1164.5
        // 左对齐位置 = 0.05 × 1600.5 ≈ 80
        let exifLine = composition.texts.first { $0.string.contains("SOY") || $0.string.contains("SONY") }
        XCTAssertNotNil(exifLine)
        XCTAssertEqual(exifLine?.align, .start)
        XCTAssertEqual(exifLine?.anchorPoint.x ?? 0, 80, accuracy: 1)
    }

    // MARK: - 同组成组居中（缺行不留孤儿）

    func testGroupStacksTwoLinesAroundTheSharedAnchor() {
        let composition = FrameComposer.compose(
            template: .barID, info: sony, photoWidth: 1600, photoHeight: 1067)
        let model = composition.texts.first { $0.string.contains("ILCE") }
        let lens = composition.texts.first { $0.string.contains("GM II") }
        XCTAssertNotNil(model)
        XCTAssertNotNil(lens)

        // 机型在上、镜头在下，且两者以 1164.5 为中心对称分布
        XCTAssertLessThan(model!.anchorPoint.y, lens!.anchorPoint.y)
        // 成组居中的是「整组的几何中心」—— 两行高度不同时，两行中心的平均值
        // 并不等于组心，所以这里比的是整组的上下边界。
        let top = model!.anchorPoint.y - model!.pointSize * 1.6 / 2
        let bottom = lens!.anchorPoint.y + lens!.pointSize * 1.6 / 2
        XCTAssertEqual((top + bottom) / 2, 1164.5, accuracy: 1)
    }

    /// 定焦机没有镜头信息时，剩下的机型那行**仍然居中**，而不是停在原来偏上的位置。
    func testSingleRemainingLineStaysCentered() {
        let fixedLens = FrameInfo(cameraMake: "RICOH", cameraModel: "GR III")
        let composition = FrameComposer.compose(
            template: .barID, info: fixedLens, photoWidth: 1600, photoHeight: 1067)

        XCTAssertEqual(composition.lineCount, 2, "只剩机型 + 品牌字标两行")
        let model = composition.texts.first { $0.string.contains("GR III") }
        XCTAssertEqual(model?.anchorPoint.y ?? 0, 1164.5, accuracy: 1.5)
    }

    func testElementWithoutAnyInfoIsDropped() {
        // 完全没有拍摄信息：文字全部消失，只剩下照片和留白
        let composition = FrameComposer.compose(
            template: .barID, info: FrameInfo(), photoWidth: 1600, photoHeight: 1067)
        XCTAssertEqual(composition.lineCount, 0)
        XCTAssertEqual(composition.canvasSize, CGSize(width: 1600, height: 1262))
    }

    // MARK: - 接进排版引擎

    func testFramePlanKeepsFullResolution() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameInfo = sony

        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1600, height: 1067)])
        XCTAssertNotNil(plan)
        // 别的排版会被压到 1080 宽，相框保留原尺寸
        XCTAssertEqual(plan?.width, 1600)
        XCTAssertEqual(plan?.height, 1262)
        XCTAssertGreaterThan(plan?.frameTexts.count ?? 0, 0)
        XCTAssertEqual(plan?.layers.count, 2, "底色 + 照片")
    }

    func testFrameIsPerInputAndTemplateIsSelectable() {
        XCTAssertTrue(LayoutKind.frame.inputRule.perInput)
        XCTAssertFalse(LayoutKind.frame.usesSampledColor)
        XCTAssertEqual(LayoutOptions.defaults(for: .frame).frameTemplateID, FrameTemplate.builtIn.first?.id)

        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = FrameTemplate.barDark.id
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1200, height: 800)])
        XCTAssertEqual(plan?.colors["bg_color"], LayoutColor(red: 0x0C, green: 0x0C, blue: 0x0C))
    }

    func testEveryBuiltInTemplateRendersWithoutInfo() {
        for template in FrameTemplate.builtIn {
            var options = LayoutOptions.defaults(for: .frame)
            options.frameTemplateID = template.id
            let plan = LayoutPlanner.plan(
                kind: .frame, options: options, sources: [solidImage(width: 1000, height: 700)])
            XCTAssertNotNil(plan, "\(template.id) 应该能出图")
            // 信息条只加下留白，所以是变高而不是变宽
            XCTAssertGreaterThan(plan?.height ?? 0, 700, "\(template.id) 画布应该比照片高")
        }
    }
}
