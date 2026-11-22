import XCTest
import CoreGraphics
import CoreText
@testable import PhotoBrowserCore

/// 相框里品牌标志和参数行贴太近时的避让。
///
/// 相框模板是按「品牌字标」排的 —— 字标又宽又矮。换成 Apple 这种竖高图形标志后，
/// 同样尺寸要高出一大截，留白放大之后就会压到底下那行参数文字上。
final class FrameLogoAvoidanceTests: XCTestCase {

    /// Apple 的图形标志：竖高（长宽比 0.813），比字标高得多。
    private let apple = FrameInfo(
        cameraMake: "Apple",
        cameraModel: "iPhone 15 Pro",
        lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
        focalLength: 24,
        focalLength35: 24,
        aperture: 1.78,
        exposureTime: 1.0 / 358,
        iso: 80)

    private func template(_ id: String) -> FrameTemplate {
        FrameTemplate.template(id: id)!
    }

    // MARK: - 避让本身

    /// 标志和文字的矩形不许相交 —— 不管什么模板、什么留白倍数。
    func testLogoNeverOverlapsText() throws {
        let cases: [(String, Int, Int, CGFloat)] = [
            ("bar-id", 3024, 4032, 1.0),
            ("bar-id", 3024, 4032, 1.6),
            ("bar-dark", 3024, 4032, 1.8),
            ("bar-exif", 3024, 4032, 1.6),
            ("bar-exif", 4032, 3024, 1.5),
            ("bar-full", 3024, 4032, 1.8),
            ("gallery-split", 3024, 4032, 1.8),
            ("mag-cover", 3024, 4032, 1.6),
            ("border-stack", 3024, 4032, 1.8),
            ("margin-logo", 3024, 4032, 1.8),
            ("dual-bar", 3024, 4032, 1.6),
            ("text-margin", 3024, 4032, 1.8)
        ]
        for (id, width, height, marginScale) in cases {
            let composition = FrameComposer.compose(
                template: template(id),
                info: apple,
                photoWidth: width,
                photoHeight: height,
                marginScale: marginScale)
            for logo in composition.logos {
                for text in composition.texts {
                    let box = try XCTUnwrap(textBox(text))
                    let overlapX = min(logo.rect.maxX, box.maxX) - max(logo.rect.minX, box.minX)
                    let overlapY = min(logo.rect.maxY, box.maxY) - max(logo.rect.minY, box.minY)
                    XCTAssertFalse(
                        overlapX > 0.5 && overlapY > 0.5,
                        "\(id)（留白 \(marginScale)×）标志压住了「\(text.string)」"
                            + "，重叠 \(Int(overlapX))×\(Int(overlapY))")
                }
            }
        }
    }

    /// 全部内置模板跑一遍都不许相交（换别的品牌也查一遍）。
    func testAllBuiltInTemplatesStayClear() throws {
        let infos: [(String, FrameInfo)] = [
            ("Apple", apple),
            ("Canon", FrameInfo(
                cameraMake: "Canon",
                cameraModel: "Canon EOS R5 Mark II",
                lensModel: "RF24-70mm F2.8 L IS USM",
                focalLength: 24,
                aperture: 2.8,
                exposureTime: 1.0 / 500,
                iso: 100)),
            ("Sony", FrameInfo(
                cameraMake: "SONY",
                cameraModel: "ILCE-7M4",
                lensModel: "FE 24-70mm F2.8 GM II",
                focalLength: 24,
                aperture: 2.8,
                exposureTime: 1.0 / 500,
                iso: 400))
        ]
        for (name, info) in infos {
            for builtIn in FrameTemplate.builtIn {
                for marginScale in [1.0, 1.4, 1.8] {
                    let composition = FrameComposer.compose(
                        template: builtIn,
                        info: info,
                        photoWidth: 3024,
                        photoHeight: 4032,
                        marginScale: marginScale)
                    for logo in composition.logos {
                        for text in composition.texts {
                            let box = try XCTUnwrap(textBox(text))
                            let overlapX = min(logo.rect.maxX, box.maxX)
                                - max(logo.rect.minX, box.minX)
                            let overlapY = min(logo.rect.maxY, box.maxY)
                                - max(logo.rect.minY, box.minY)
                            XCTAssertFalse(
                                overlapX > 0.5 && overlapY > 0.5,
                                "\(name) / \(builtIn.id)（留白 \(marginScale)×）"
                                    + "标志压住了「\(text.string)」")
                        }
                    }
                }
            }
        }
    }

    /// 默认留白下本来就不挤 —— 避让不该乱动东西。
    func testDefaultMarginKeepsPlacementsUntouched() throws {
        for builtIn in FrameTemplate.builtIn {
            let composition = FrameComposer.compose(
                template: builtIn,
                info: apple,
                photoWidth: 3024,
                photoHeight: 4032)
            var logos = composition.logos
            var texts = composition.texts
            FrameComposer.separateFrameLogos(
                logos: &logos,
                texts: &texts,
                canvas: composition.canvasSize,
                reference: frameLayoutReference(photoWidth: 3024, photoHeight: 4032))
            XCTAssertEqual(logos, composition.logos, "\(builtIn.id)：标志不该被动")
            XCTAssertEqual(texts, composition.texts, "\(builtIn.id)：文字不该被动")
        }
    }

    /// 文字往下挪之后，标志和文字之间要真的留出间距。
    func testSeparatedLogoKeepsAGap() throws {
        let composition = FrameComposer.compose(
            template: template("bar-exif"),
            info: apple,
            photoWidth: 3024,
            photoHeight: 4032,
            marginScale: 1.6)
        let logo = try XCTUnwrap(composition.logos.first)
        let text = try XCTUnwrap(composition.texts.first)
        let box = try XCTUnwrap(textBox(text))
        let gap = box.minY - logo.rect.maxY
        XCTAssertGreaterThan(gap, 0, "标志的下沿要在文字上沿之上")
    }

    /// 同组的几行要整组一起挪 —— 组内是垂直居中的一整块，只挪一行会歪。
    func testGroupedLinesMoveTogether() throws {
        let composition = FrameComposer.compose(
            template: template("bar-id"),
            info: apple,
            photoWidth: 3024,
            photoHeight: 4032,
            marginScale: 1.8)
        let grouped = composition.texts.filter { $0.group != nil }
        XCTAssertGreaterThanOrEqual(grouped.count, 2, "bar-id 的机型和镜头是同一组")
        // 组内各行的间距在避让前后保持不变。
        var gaps: [CGFloat] = []
        for pair in zip(grouped, grouped.dropFirst()) {
            gaps.append(pair.1.anchorPoint.y - pair.0.anchorPoint.y)
        }
        XCTAssertEqual(gaps.count, grouped.count - 1)

        var logos = composition.logos
        var texts = composition.texts
        FrameComposer.separateFrameLogos(
            logos: &logos,
            texts: &texts,
            canvas: composition.canvasSize,
            reference: frameLayoutReference(photoWidth: 3024, photoHeight: 4032))
        let moved = texts.filter { $0.group != nil }
        for (index, pair) in zip(moved, moved.dropFirst()).enumerated() {
            XCTAssertEqual(
                pair.1.anchorPoint.y - pair.0.anchorPoint.y,
                gaps[index],
                accuracy: 0.001,
                "同组的两行要一起挪，相对间距不变")
        }
    }

    /// 图内叠加那一族（标志压在照片上）不参与避让 —— 它们本来就在照片里。
    func testOverlayTemplatesAreNotTouched() throws {
        let composition = FrameComposer.compose(
            template: template("overlay-stack"),
            info: apple,
            photoWidth: 3024,
            photoHeight: 4032)
        var logos = composition.logos
        var texts = composition.texts
        let beforeLogos = logos
        let beforeTexts = texts
        FrameComposer.separateFrameLogos(
            logos: &logos,
            texts: &texts,
            canvas: composition.canvasSize,
            reference: frameLayoutReference(photoWidth: 3024, photoHeight: 4032))
        XCTAssertEqual(logos, beforeLogos)
        XCTAssertEqual(texts, beforeTexts)
    }

    // MARK: - 小工具

    /// 一行文字实际占的矩形（按真实排版度量算，不是按字号估）。
    private func textBox(_ text: FrameTextPlacement) -> CGRect? {
        let font = LayoutRenderer.frameFont(role: text.role, size: text.pointSize, weight: text.weight)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        if text.tracking != 0 { attributes[kCTKernAttributeName] = text.tracking }
        guard let attributed = CFAttributedStringCreate(
                nil, text.string as CFString, attributes as CFDictionary) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let height = max(1, ascent + descent)

        let left: CGFloat
        switch text.align {
        case .start: left = text.anchorPoint.x
        case .center: left = text.anchorPoint.x - width / 2
        case .end: left = text.anchorPoint.x - width
        }
        return CGRect(
            x: left,
            y: text.anchorPoint.y - height / 2,
            width: width,
            height: height)
    }
}
