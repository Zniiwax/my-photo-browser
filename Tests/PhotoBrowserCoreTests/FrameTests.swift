import XCTest
import CoreGraphics
import CoreText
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

    /// 按 id 取内置模板（取不到就直接崩，测试里这样更响）。
    private func t(_ id: String) -> FrameTemplate { FrameTemplate.template(id: id)! }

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

    /// 相框的 grotesk 用的是随包分发的 Outfit，不是系统字体 ——
    /// 这是和参考实现观感一致的关键。
    func testGroteskUsesBundledOutfit() {
        let regular = LayoutRenderer.frameFont(role: .grotesk, size: 40, weight: .regular)
        let bold = LayoutRenderer.frameFont(role: .grotesk, size: 40, weight: .bold)
        let regularName = CTFontCopyPostScriptName(regular) as String
        let boldName = CTFontCopyPostScriptName(bold) as String

        XCTAssertTrue(regularName.hasPrefix("Outfit"), "实际用了 \(regularName)")
        XCTAssertTrue(boldName.hasPrefix("Outfit"), "实际用了 \(boldName)")
        XCTAssertNotEqual(regularName, boldName, "字重轴应该真的生效")
    }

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
        // 真实 EXIF 里两件事同时发生：厂商字段带公司后缀，机型号又把品牌写了一遍。
        // 尼康是 NIKON CORPORATION + NIKON Z 8，佳能是 Canon + Canon EOS R5 ——
        // 照字面拼就是「尼康 尼康 Z8」。
        let nikon = FrameInfo(cameraMake: "NIKON CORPORATION", cameraModel: "NIKON Z 8")
        XCTAssertEqual(nikon.cameraText, "NIKON Z 8")
        XCTAssertEqual(nikon.brandText, "NIKON")

        XCTAssertEqual(
            FrameInfo(cameraMake: "Canon", cameraModel: "Canon EOS R5").cameraText,
            "Canon EOS R5")

        // 机型号里没有品牌的照常拼起来。
        XCTAssertEqual(
            FrameInfo(cameraMake: "SONY", cameraModel: "ILCE-7M4").cameraText,
            "SONY ILCE-7M4")
        XCTAssertEqual(
            FrameInfo(cameraMake: "Apple", cameraModel: "iPhone 15 Pro").cameraText,
            "Apple iPhone 15 Pro")
        XCTAssertEqual(
            FrameInfo(cameraMake: "FUJIFILM", cameraModel: "X-T5").cameraText,
            "FUJIFILM X-T5")

        // 公司后缀要能连着剥几层。
        let ricoh = FrameInfo(cameraMake: "RICOH IMAGING COMPANY, LTD.", cameraModel: "GR III")
        XCTAssertEqual(ricoh.brandText, "RICOH")
        XCTAssertEqual(ricoh.cameraText, "RICOH GR III")
        XCTAssertEqual(
            FrameInfo(cameraMake: "LEICA CAMERA AG", cameraModel: "LEICA M11").cameraText,
            "LEICA M11")

        // 只有一半信息、或者两边写成同一个词。
        XCTAssertEqual(
            FrameInfo(cameraMake: "SONY", cameraModel: "SONY").cameraText, "SONY")
        XCTAssertEqual(FrameInfo(cameraModel: "ILCE-7M4").cameraText, "ILCE-7M4")
        XCTAssertEqual(FrameInfo(cameraMake: "SONY").cameraText, "SONY")
        XCTAssertNil(FrameInfo().cameraText)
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
            template: t("bar-id"), info: sony, photoWidth: 1600, photoHeight: 1067)

        XCTAssertEqual(composition.canvasSize, CGSize(width: 1600, height: 1262))
        XCTAssertEqual(composition.photoRect, CGRect(x: 0, y: 0, width: 1600, height: 1067))
        XCTAssertEqual(composition.background, LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF))
    }

    func testMarginScaleScalesThePadding() {
        let wide = FrameComposer.compose(
            template: t("bar-id"), info: sony,
            photoWidth: 1600, photoHeight: 1067, marginScale: 1.5)
        // 195 × 1.5 ≈ 293
        XCTAssertEqual(wide.canvasSize.height, 1360)
        XCTAssertEqual(wide.photoRect.width, 1600, "照片本身不变，只有留白跟着变")
    }

    func testAnchorPlacesLineInTheBottomBand() {
        let composition = FrameComposer.compose(
            template: t("bar-id"), info: sony, photoWidth: 1600, photoHeight: 1067)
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
            template: t("bar-id"), info: sony, photoWidth: 1600, photoHeight: 1067)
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
            template: t("bar-id"), info: fixedLens, photoWidth: 1600, photoHeight: 1067)

        XCTAssertEqual(composition.lineCount, 1, "镜头那行没了，只剩机型")
        let model = composition.texts.first { $0.string.contains("GR III") }
        XCTAssertEqual(model?.anchorPoint.y ?? 0, 1164.5, accuracy: 1.5)
    }

    func testElementWithoutAnyInfoIsDropped() {
        // 完全没有拍摄信息：文字全部消失，只剩下照片和留白
        let composition = FrameComposer.compose(
            template: t("bar-id"), info: FrameInfo(), photoWidth: 1600, photoHeight: 1067)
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
        options.frameTemplateID = t("bar-dark").id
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
            // 画布永远不会比照片小；有留白的模板会更大
            XCTAssertGreaterThanOrEqual(plan?.width ?? 0, 1000, "\(template.id) 画布不该比照片窄")
            XCTAssertGreaterThanOrEqual(plan?.height ?? 0, 700, "\(template.id) 画布不该比照片矮")
        }
    }

    func testTemplatesAreGroupedIntoFamilies() {
        let groups = FrameTemplate.grouped()
        XCTAssertEqual(groups.count, 6)
        XCTAssertEqual(FrameTemplate.builtIn.count, 22)
        for group in groups {
            XCTAssertFalse(group.templates.isEmpty)
            XCTAssertTrue(group.templates.allSatisfy { $0.family == group.family })
        }
    }

    // MARK: - 品牌标志

    func testBrandIsMatchedFromExifMake() {
        let registry = FrameLogoRegistry.bundled
        XCTAssertEqual(registry.brand(forCameraMake: "SONY")?.id, "sony")
        XCTAssertEqual(registry.brand(forCameraMake: "NIKON CORPORATION")?.id, "nikon")
        XCTAssertEqual(registry.brand(forCameraMake: "Panasonic")?.id, "lumix")
        XCTAssertNil(registry.brand(forCameraMake: "某个没收录的牌子"))
        XCTAssertNil(registry.brand(forCameraMake: nil))
    }

    func testLogoIsPlacedAndTinted() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "bar-id"
        options.frameInfo = sony
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1600, height: 1067)])

        XCTAssertEqual(plan?.frameLogos.count, 1)
        let placement = plan?.frameLogos.first
        XCTAssertEqual(placement?.asset, "sony/symbol")
        // Sony 的 α 标有标志色，模板没指定颜色时应该用它
        XCTAssertEqual(placement?.tint, LayoutColor(red: 0xF4, green: 0x75, blue: 0x21))
        // 右下角
        XCTAssertGreaterThan(placement?.rect.midX ?? 0, 800)
        XCTAssertGreaterThan(placement?.rect.midY ?? 0, 1067)
    }

    func testColorLockedLogoKeepsItsOwnColors() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "bar-id"
        options.frameInfo = FrameInfo(cameraMake: "Leica Camera AG", cameraModel: "M11")
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1200, height: 800)])

        // 徕卡红点是锁色的：不染色，保留 SVG 原色
        XCTAssertEqual(plan?.frameLogos.first?.asset, "leica/symbol")
        XCTAssertNil(plan?.frameLogos.first?.tint)
    }

    func testUnknownBrandDropsTheLogoButKeepsTheText() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "bar-id"
        options.frameInfo = FrameInfo(cameraMake: "没收录的牌子", cameraModel: "X100")
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1200, height: 800)])

        XCTAssertEqual(plan?.frameLogos.count, 0, "匹配不到品牌就不画标志")
        XCTAssertGreaterThan(plan?.frameTexts.count ?? 0, 0, "文字照常")
    }

    func testDarkTemplateTintsTheLogoLight() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "bar-dark"
        options.frameInfo = sony
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1200, height: 800)])
        // 深底模板显式指定了浅色，压过品牌标志色
        XCTAssertEqual(plan?.frameLogos.first?.tint, .frameLight)
    }

    // MARK: - 图内叠加的压暗层

    func testOverlayTemplatesHaveAScrim() {
        for template in FrameTemplate.builtIn where template.family == .overlay {
            XCTAssertNotNil(template.scrim, "\(template.id) 应该有压暗层")
            XCTAssertEqual(template.padding.bottom, 0, "\(template.id) 不该有留白")
        }
        XCTAssertNil(FrameTemplate.template(id: "bar-id")?.scrim, "信息条不需要压暗层")
    }

    func testScrimEdgeIsRespected() {
        XCTAssertEqual(FrameTemplate.template(id: "overlay-top")?.scrim?.edge, .top)
        XCTAssertEqual(FrameTemplate.template(id: "overlay-exif")?.scrim?.edge, .bottom)
    }

    /// 一个和渲染器同构的位图上下文：左上原点、黑底。
    private func flippedContext(width: Int, height: Int) -> CGContext {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(LayoutColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    /// 取亮度要按「画布坐标（左上原点）」读，不能按位图内存顺序猜 ——
    /// 猜错了就是白字黑字整个反过来。
    func testLuminanceSamplingUsesCanvasCoordinates() {
        let context = flippedContext(width: 400, height: 400)
        // 画布上半是亮的。
        context.setFillColor(LayoutColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))

        let top = LayoutRenderer.sampleLuminance(
            in: CGRect(x: 100, y: 60, width: 200, height: 40),
            context: context, canvas: CGSize(width: 400, height: 400))
        let bottom = LayoutRenderer.sampleLuminance(
            in: CGRect(x: 100, y: 300, width: 200, height: 40),
            context: context, canvas: CGSize(width: 400, height: 400))

        XCTAssertGreaterThan(top, 0.95, "上半应该是白的")
        XCTAssertLessThan(bottom, 0.05, "下半应该是黑的")
    }

    /// 图内叠加那一族的文字颜色跟着背后的亮度走：亮底用深字、暗底用白字。
    func testOverlayTextPicksContrastingColor() {
        let context = flippedContext(width: 400, height: 400)
        context.setFillColor(LayoutColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))

        let template = t("overlay-exif")
        let plan = LayoutPlan(
            kind: .frame,
            canvasSize: CGSize(width: 400, height: 400),
            layers: [],
            frameScrim: template.scrim)

        func color(atY y: CGFloat) -> LayoutColor {
            let text = FrameTextPlacement(
                string: "f/2.8", anchorPoint: CGPoint(x: 200, y: y), align: .center,
                pointSize: 20, role: .grotesk, weight: .regular,
                color: .white, tracking: 0, rotation: 0)
            return LayoutRenderer.overlayAdjusted(text, plan: plan, context: context).0.color
        }

        XCTAssertEqual(color(atY: 80), .frameInk, "压在亮底上要用深字")
        XCTAssertEqual(color(atY: 340), .frameLight, "压在暗底上要用白字")
    }

    /// 随便怎么组合都不该有元素跑出画布 —— 22 个模板 × 各种照片比例 × 各个品牌。
    func testNoTemplateLetsElementsEscapeTheCanvas() {
        let registry = FrameLogoRegistry.bundled
        XCTAssertFalse(registry.brands.isEmpty, "随包标志库没读到")

        let shapes: [(String, Int, Int)] = [
            ("3:2 横", 1600, 1067),
            ("2:3 竖", 1067, 1600),
            ("1:1 方", 1200, 1200),
            ("16:9 宽", 1920, 1080),
            ("9:16 长竖", 1080, 1920)
        ]
        // 有完整信息的、也有只剩机型的（取不到值的行会整行消失，锚点随之变化）。
        let infos = [
            sony,
            FrameInfo(cameraMake: "Sony", cameraModel: "ILCE-7M4"),
            FrameInfo(cameraMake: "RICOH IMAGING", cameraModel: "GR III"),
            // iPhone：厂商是 Apple，而且镜头串长得离谱，信息条那行最容易顶出去。
            FrameInfo(
                cameraMake: "Apple", cameraModel: "iPhone 15 Pro",
                lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
                focalLength: 6.765, focalLength35: 24, aperture: 1.78,
                exposureTime: 1.0 / 120, iso: 64),
            FrameInfo(cameraMake: "Canon", cameraModel: "EOS R5",
                      lensModel: "RF 24-105mm F4 L IS USM", focalLength: 105,
                      aperture: 4, exposureTime: 1.0 / 60, iso: 3200,
                      captureDate: Date(timeIntervalSince1970: 1_705_312_800))
        ]

        for template in FrameTemplate.builtIn {
            for (shapeName, width, height) in shapes {
                for info in infos {
                    let composition = FrameComposer.compose(
                        template: template, info: info,
                        photoWidth: width, photoHeight: height)
                    let issues = FrameAudit.issues(template: template, composition: composition)
                    XCTAssertTrue(
                        issues.isEmpty,
                        "\(template.id) × \(shapeName)：\(issues.map(\.detail).joined(separator: "；"))")
                }
            }
        }
    }

    /// 竖条只有画布的十分之一出头宽，横向字标躺不下 —— 要转成竖排，而且不能压到照片上。
    func testWideWordmarkInASideStripIsRotatedAndKeptInside() {
        // 理光只有字标，而 vbar-left 点名要图标 —— 会降级成字标。
        let info = FrameInfo(cameraMake: "RICOH IMAGING", cameraModel: "GR III")
        let cases: [(id: String, padding: CGFloat)] = [("vbar-left", 0.11), ("vbar-right", 0.12)]
        for (id, padding) in cases {
            let composition = FrameComposer.compose(
                template: t(id), info: info, photoWidth: 1600, photoHeight: 1067)
            let logo = try! XCTUnwrap(composition.logos.first)
            let box = logo.visualRect
            let stripWidth = padding * frameLayoutReference(photoWidth: 1600, photoHeight: 1067)

            XCTAssertEqual(logo.rotation, 90, "\(id) 的横向字标应该顺着竖条竖起来")
            XCTAssertLessThanOrEqual(box.width, stripWidth, "\(id) 的标志比竖条还宽")
            XCTAssertTrue(
                CGRect(origin: .zero, size: composition.canvasSize).contains(box),
                "\(id) 的标志出画布了：\(FrameAudit.describe(box))")
            XCTAssertTrue(
                composition.photoRect.intersection(box).isNull,
                "\(id) 的标志压到照片上了")
        }
    }

    /// iPhone 的 EXIF 厂商是 `Apple`，但标志库里只有图案、没有字标。
    /// 要字标的模板得降级到图案，双标模板得走「只剩一个」的挪位 —— 不能空着。
    func testAppleFallsBackToItsSymbol() {
        let registry = FrameLogoRegistry.bundled
        XCTAssertNotNil(registry.brand(forCameraMake: "Apple"), "Apple 没进匹配表")
        XCTAssertNotNil(registry.brand(forCameraMake: "APPLE"))
        let apple = try! XCTUnwrap(registry.brand(id: "apple"))
        XCTAssertNotNil(apple.variant(strict: .symbol), "apple 应该只有图案变体")
        XCTAssertNil(apple.variant(strict: .wordmark), "apple 不该有字标")
        XCTAssertFalse(
            try! XCTUnwrap(apple.variant(strict: .symbol)).colorLocked,
            "苹果图案是单色标，应该跟着模板染色")

        let info = FrameInfo(
            cameraMake: "Apple", cameraModel: "iPhone 15 Pro",
            lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
            focalLength: 6.765, focalLength35: 24, aperture: 1.78,
            exposureTime: 1.0 / 120, iso: 64)
        let photo = solidImage(width: 1200, height: 1600)

        // 要字标的模板：降级成图案，而且只有这一个标志。
        for id in ["margin-logo", "margin-tb"] {
            let composition = FrameComposer.compose(
                template: t(id), info: info,
                photoWidth: photo.width, photoHeight: photo.height)
            XCTAssertEqual(composition.logos.count, 1, "\(id) 没画出标志")
        }
        // 双标模板：strict 只认指定形态，所以只剩一个 —— 该挪到居中位。
        let dual = FrameComposer.compose(
            template: t("dual-stack"), info: info,
            photoWidth: photo.width, photoHeight: photo.height)
        XCTAssertEqual(dual.logos.count, 1, "dual-stack 应该只剩一个标志（走 solo 挪位）")
    }

    // MARK: - 双标

    func testSingleLogoUsesSoloAnchor() {
        // 索尼只有 symbol 和 wordmark、没有 lockup；用一个只要 lockup 的模板思路来验：
        // 这里直接验「双标模板碰上只有一个标志可用的品牌时会不会挪位」。
        let registry = FrameLogoRegistry.bundled
        let ricoh = try! XCTUnwrap(registry.brand(id: "ricoh"))
        // Ricoh 只有 wordmark
        XCTAssertNil(ricoh.variant(strict: .symbol))

        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "dual-bar"
        options.frameInfo = FrameInfo(
            cameraMake: "RICOH IMAGING", cameraModel: "GR III",
            focalLength: 18.3, aperture: 2.8, exposureTime: 1.0 / 250, iso: 200)
        let plan = LayoutPlanner.plan(
            kind: .frame, options: options, sources: [solidImage(width: 1600, height: 1067)])

        // 只剩 wordmark 那一个标志，它应该留在左边（soloAnchor 没改 h），
        // 而 exif 那行会顶到垂直中间
        XCTAssertEqual(plan?.frameLogos.count, 1)
        XCTAssertEqual(plan?.frameTexts.count, 1)

        let exifLine = plan?.frameTexts.first
        XCTAssertTrue(exifLine?.string.contains("f/2.8") ?? false)
        // 下留白带：bandTop 1067 + 高 195。原来的 v 是 bottom（0.68 → 1199.6），
        // soloAnchor 把它改成 center（0.5），于是落到 1164.5。
        XCTAssertEqual(exifLine?.anchorPoint.y ?? 0, 1164.5, accuracy: 1)
    }

    // MARK: - 手写贴纸

    /// 一张「手写稿」：纸面不是纯白（模拟生图模型输出的灰白底），
    /// 上面有一团纯黑的墨和一笔中灰的飞白。
    private func handwritingSample() -> CGImage {
        let width = 200, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.96, green: 0.96, blue: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(LayoutColor.black.cgColor)
        context.fill(CGRect(x: 40, y: 40, width: 60, height: 20))
        context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 120, y: 40, width: 40, height: 20))
        return context.makeImage()!
    }

    /// 抠图：墨的浓淡要变成 alpha 的浓淡，纸面（含灰白底）要全透明，还要裁到墨迹范围。
    func testMatteTurnsInkDensityIntoAlpha() {
        guard let matted = HandwritingMatte.matte(handwritingSample()) else {
            return XCTFail("抠图返回了 nil")
        }
        let pixels = Self.rgba(of: matted)

        // 裁边：墨迹本身 120×20，四边各留 1.5% × 200 = 3px。
        XCTAssertEqual(matted.width, 126, accuracy: 3)
        XCTAssertEqual(matted.height, 26, accuracy: 3)

        var alphaValues: [UInt8] = []
        for index in stride(from: 3, to: pixels.count, by: 4) {
            alphaValues.append(pixels[index])
        }
        let peak = alphaValues.max() ?? 0
        // 纯黑的墨要拉满
        XCTAssertEqual(peak, 255, "最深的墨应该是满 alpha")
        // 中灰那一笔要变成半透明，而不是被二值化成 0 或 255 —— 飞白就靠这个
        let translucent = alphaValues.filter { $0 > 20 && $0 < 235 }
        XCTAssertFalse(translucent.isEmpty, "灰笔应该留下半透明像素")
        // 纸面（含那层灰白底）必须全透明，否则贴上去会带一块灰底
        XCTAssertTrue(alphaValues.contains(0), "纸面应该被抠干净")

        // 预乘黑：颜色通道都是 0，只有 alpha 有值
        XCTAssertTrue(pixels.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == 0 },
                      "抠图结果应该是预乘黑")
    }

    /// 整页空白（比如生成失败、或者用户选错了图）要报失败，不能贴一张空图上去。
    func testMatteRejectsABlankPage() {
        let context = CGContext(
            data: nil, width: 60, height: 40,
            bitsPerComponent: 8, bytesPerRow: 60 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        XCTAssertNil(HandwritingMatte.matte(context.makeImage()!))
    }

    /// 贴纸摆在留白里，尺寸按宽高比算，且不许出画布。
    func testStickerIsPlacedInsideTheFrame() {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = "bar-id"
        options.frameInfo = sony
        options.sticker = LayoutSticker(
            id: "手写贴纸", aspect: 4,
            anchor: .bottom(.center, .center, inset: 0.05), size: 0.06)
        let photo = solidImage(width: 1600, height: 1067)
        let plan = LayoutPlanner.plan(kind: .frame, options: options, sources: [photo])
        let placement = try! XCTUnwrap(plan?.frameStickers.first)

        XCTAssertEqual(placement.rect.width / placement.rect.height, 4, accuracy: 0.01)
        XCTAssertEqual(placement.rect.height, 0.06 * 1067 * 1.5, accuracy: 1)
        XCTAssertTrue(
            CGRect(origin: .zero, size: plan!.canvasSize).contains(placement.visualRect),
            "贴纸出画布了：\(FrameAudit.describe(placement.visualRect))")
    }

    /// 取一张图的 RGBA 字节（统一转成预乘 RGBA8，方便按下标断言）。
    private static func rgba(of image: CGImage) -> [UInt8] {
        let width = image.width, height = image.height
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let buffer = context.data!.assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: buffer, count: width * height * 4))
    }
}
