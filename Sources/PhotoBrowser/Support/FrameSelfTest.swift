import Foundation
import CoreGraphics
import CoreText
import PhotoBrowserCore

/// 无界面自检：`PhotoBrowser --selftest-frames [文件夹]`
///
/// 把 **22 个相框模板 × 横竖两种照片 × 各个品牌** 全跑一遍：
/// 出图、体检、拼成对照图。人眼只要看几张拼图，不用一个个点开。
enum FrameSelfTest {

    static func run(folderPath: String?) -> Never {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserFrameSelfTest", isDirectory: true)
        print("相框自检 · 输出目录：\(output.path)")
        if let folderPath { print("照片目录：\(folderPath)") }

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await execute(folderPath: folderPath, output: output)
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }

    // MARK: - 主流程

    private static func execute(folderPath: String?, output: URL) async {
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let photos = await loadPhotos(folderPath: folderPath)
        print("底图：\(photos.map { "\($0.name) \($0.image.width)×\($0.image.height)" }.joined(separator: " · "))")
        print("")
        print("字体（随包资源 \(FrameFontRole.bundledFontsAvailable ? "已加载" : "缺失，正在回退系统字体")）")
        for role in FrameFontRole.allCases {
            let weights = FrameWeight.allCases
                .map { "\($0.rawValue)=\(role.resolvedFontName(weight: $0))" }
                .joined(separator: "  ")
            print("  \(role.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) \(weights)")
        }
        let probe = "Sony ILCE-7M4"
        let probeWidths = FrameWeight.allCases
            .map { "\($0.rawValue)=\(String(format: "%.1f", FrameFontRole.grotesk.measuredWidth(probe, weight: $0)))" }
            .joined(separator: "  ")
        print("  宽度探针「\(probe)」@100pt：\(probeWidths)")
        let axes = FrameWeight.allCases
            .map { weight -> String in
                let variation = FrameFontRole.grotesk.resolvedVariation(weight: weight)
                let text = variation.isEmpty
                    ? "—"
                    : variation.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
                return "\(weight.rawValue)=\(text)"
            }
            .joined(separator: "  ")
        print("  变量轴：\(axes)")
        print("")

        if let strip = fontStrip() {
            let url = output.appendingPathComponent("字体-字重对照.png")
            _ = try? LayoutExporter.writePNG(strip, to: url)
            print("字重对照图：\(url.path)")
        }

        var failureCount = 0
        var sheets: [(title: String, images: [(String, CGImage)])] = []

        // ── 1. 模板 × 照片形态 ──
        for family in FrameFamily.allCases {
            let templates = FrameTemplate.builtIn.filter { $0.family == family }
            var cells: [(String, CGImage)] = []
            for template in templates {
                for photo in photos {
                    let info = demoInfo(for: photo)
                    let composition = FrameComposer.compose(
                        template: template,
                        info: info,
                        photoWidth: photo.image.width,
                        photoHeight: photo.image.height)
                    let issues = FrameAudit.issues(template: template, composition: composition)

                    let plan = LayoutPlanner.plan(
                        kind: .frame,
                        options: frameOptions(template: template, info: info),
                        sources: [photo.image])
                    guard let plan, let rendered = LayoutRenderer.render(plan: plan, sources: [photo.image]) else {
                        print("✗ \(template.id) 渲染失败")
                        failureCount += 1
                        continue
                    }

                    let mark = issues.isEmpty ? "✓" : "✗"
                    let lines = composition.texts.map(\.string).joined(separator: " / ")
                    let logo = composition.logos.map { ($0.asset as NSString).lastPathComponent }.joined(separator: "+")
                    print("\(mark) \(template.id.padding(toLength: 18, withPad: " ", startingAt: 0))"
                        + " \(Int(composition.canvasSize.width))×\(Int(composition.canvasSize.height))"
                        + " 文字[\(lines.isEmpty ? "—" : lines)]"
                        + " 标志[\(logo.isEmpty ? "—" : logo)]")
                    for issue in issues {
                        print("    · \(issue.detail)")
                        failureCount += 1
                    }

                    let name = "\(template.id)-\(photo.name)"
                    _ = try? LayoutExporter.writePNG(
                        rendered, to: output.appendingPathComponent("\(name).png"))
                    cells.append((name, rendered))
                }
            }
            if !cells.isEmpty { sheets.append((family.rawValue, cells)) }
        }

        // ── 2. 品牌覆盖：每个品牌的每个形态都点名要一次 ──
        print("")
        print("品牌覆盖（点名要某形态时能不能拿到）")
        var brandCells: [(String, CGImage)] = []
        // 拼图里换着品牌出，才看得到「没有图标形态的品牌」在竖条 / 双标里的表现。
        let showcase = ["sony", "canon", "apple", "ricoh", "leica", "hasselblad", "insta360"]
        var showcaseIndex = 0
        let logoBearingTemplates = FrameTemplate.builtIn.filter { template in
            template.elements.contains { if case .logo = $0 { return true } else { return false } }
        }
        for template in logoBearingTemplates {
            for brand in FrameLogoRegistry.bundled.brands {
                let info = FrameInfo(
                    cameraMake: brand.name, cameraModel: brand.name + " X1",
                    lensModel: "Test 35mm F1.4", focalLength: 35, aperture: 2,
                    exposureTime: 1.0 / 250, iso: 400)
                let composition = FrameComposer.compose(
                    template: template, info: info,
                    photoWidth: photos[0].image.width, photoHeight: photos[0].image.height)
                let issues = FrameAudit.issues(template: template, composition: composition)
                if !issues.isEmpty {
                    print("✗ \(template.id) × \(brand.id)："
                        + issues.map(\.detail).joined(separator: "；"))
                    failureCount += 1
                }
            }
            let brandID = showcase[showcaseIndex % showcase.count]
            showcaseIndex += 1
            let brand = FrameLogoRegistry.bundled.brand(id: brandID)
            let info = FrameInfo(
                cameraMake: brand?.name ?? "Sony",
                cameraModel: "\(brand?.name ?? "Sony") ILCE-7M4",
                lensModel: "FE 35mm F1.4 GM",
                focalLength: 35, aperture: 1.4, exposureTime: 1.0 / 200, iso: 400)
            if let plan = LayoutPlanner.plan(
                    kind: .frame,
                    options: frameOptions(template: template, info: info),
                    sources: [photos[0].image]),
               let rendered = LayoutRenderer.render(plan: plan, sources: [photos[0].image]) {
                brandCells.append(("\(template.id)-\(brandID)", rendered))
                _ = try? LayoutExporter.writePNG(
                    rendered,
                    to: output.appendingPathComponent("品牌-\(template.id)-\(brandID).png"))
            }
        }
        // 顺便把数量打出来：README 里写的品牌 / 变体数就是这两个数字，飘了这里一眼能看见。
        let registry = FrameLogoRegistry.bundled
        let variantCount = registry.brands.reduce(0) { $0 + $1.variants.count }
        print("品牌覆盖：\(registry.brands.count) 个品牌 / \(variantCount) 个变体 × 含标志的模板，无问题则上面没有输出")
        if !brandCells.isEmpty { sheets.append(("brands", brandCells)) }

        // ── 2b. 专项：只缺某个形态的品牌 ──
        //
        // Apple 只有图标、Nikon 只有字标 —— 降级链在它们身上只用得上后半段，最容易在某个
        // 模板里露馅（iPhone 的镜头串还长得离谱）。每个都把全部模板出一遍。
        let specialCases: [(id: String, info: FrameInfo)] = [
            ("apple", FrameInfo(
                cameraMake: "Apple", cameraModel: "iPhone 15 Pro",
                lensModel: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
                focalLength: 6.765, focalLength35: 24, aperture: 1.78,
                exposureTime: 1.0 / 120, iso: 64,
                captureDate: Date(timeIntervalSince1970: 1_705_312_800))),
            ("nikon", FrameInfo(
                cameraMake: "NIKON CORPORATION", cameraModel: "NIKON Z 8",
                lensModel: "NIKKOR Z 24-70mm f/2.8 S",
                focalLength: 24, aperture: 2.8, exposureTime: 1.0 / 400, iso: 200,
                captureDate: Date(timeIntervalSince1970: 1_705_312_800)))
        ]
        for special in specialCases {
            print("")
            print("\(special.id) 专项（\(special.info.cameraText ?? "—")）")
            var cells: [(String, CGImage)] = []
            for template in logoBearingTemplates {
                let composition = FrameComposer.compose(
                    template: template, info: special.info,
                    photoWidth: photos[0].image.width, photoHeight: photos[0].image.height)
                let issues = FrameAudit.issues(template: template, composition: composition)
                for issue in issues {
                    print("✗ \(template.id)：\(issue.detail)")
                    failureCount += 1
                }
                guard let plan = LayoutPlanner.plan(
                        kind: .frame,
                        options: frameOptions(template: template, info: special.info),
                        sources: [photos[0].image]),
                      let rendered = LayoutRenderer.render(plan: plan, sources: [photos[0].image])
                else { continue }
                _ = try? LayoutExporter.writePNG(
                    rendered, to: output.appendingPathComponent("\(special.id)-\(template.id).png"))
                cells.append((template.id, rendered))
                print("  \(template.id.padding(toLength: 18, withPad: " ", startingAt: 0))"
                    + " 标志[\(composition.logos.map { ($0.asset as NSString).lastPathComponent }.joined(separator: "+"))]")
            }
            if !cells.isEmpty { sheets.append((special.id, cells)) }
        }

        // ── 3. 残缺 EXIF：不该出现字面量占位符 ──
        print("")
        print("残缺 EXIF（只有机型，没有镜头 / 参数）")
        let bare = FrameInfo(cameraMake: "Sony", cameraModel: "ILCE-7M4")
        for template in FrameTemplate.builtIn {
            let composition = FrameComposer.compose(
                template: template, info: bare,
                photoWidth: photos[0].image.width, photoHeight: photos[0].image.height)
            let literal = composition.texts.map(\.string).filter { $0.contains("{") }
            if !literal.isEmpty {
                print("✗ \(template.id) 留下了占位符：\(literal)")
                failureCount += 1
            }
            let issues = FrameAudit.issues(template: template, composition: composition)
            for issue in issues where issue.kind != .emptyLogo {
                print("✗ \(template.id) 残缺 EXIF 下出格：\(issue.detail)")
                failureCount += 1
            }
        }
        print("残缺 EXIF：检查 22 个模板")

        // ── 4. 拼对照图 ──
        print("")
        for sheet in sheets {
            let url = output.appendingPathComponent("对照-\(sheet.title).png")
            if let image = contactSheet(title: sheet.title, cells: sheet.images) {
                _ = try? LayoutExporter.writePNG(image, to: url)
                print("对照图：\(url.lastPathComponent)（\(sheet.images.count) 格）")
            }
        }

        print("")
        print(failureCount == 0
            ? "结果：22 个模板全部通过。"
            : "结果：\(failureCount) 处问题。")
    }

    // MARK: - 底图

    private struct Photo {
        let name: String
        let image: CGImage
        let info: FrameInfo?
    }

    /// 优先用真实照片（能看到真的 EXIF 和真的画面），没有就现造几张不同比例的。
    private static func loadPhotos(folderPath: String?) async -> [Photo] {
        var found: [MediaItem] = []
        if let folderPath {
            let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
            let scanner = MediaScanner(includeVideos: false, batchSize: 64)
            for await event in scanner.scan(folder: folder) {
                if case .batch(let items) = event {
                    found.append(contentsOf: items.filter { $0.kind == .photo })
                }
            }
        }

        // 挑横竖各一张：模板在不同比例下的锚点逻辑不一样。
        var picked: [Photo] = []
        var seenOrientations: Set<Bool> = []
        for item in found {
            guard let image = LayoutImageLoader.load(url: item.url, maxPixelSize: 1600) else { continue }
            let isLandscape = image.width >= image.height
            guard !seenOrientations.contains(isLandscape) else { continue }
            seenOrientations.insert(isLandscape)
            let details = await MediaMetadataReader.loadDetails(
                url: item.url, kind: item.kind, fileSize: item.fileSize, fileDate: item.fileDate)
            let info = FrameInfo(details)
            picked.append(Photo(
                name: isLandscape ? "横" : "竖",
                image: image,
                info: info.isEmpty ? nil : info))
            if picked.count == 2 { break }
        }
        if picked.count >= 2 { return picked }

        // 兜底：自己造。三种比例各一张。
        let synthetic: [(String, Int, Int)] = [("横", 1600, 1067), ("竖", 1067, 1600), ("方", 1200, 1200)]
        var photos = picked
        for (name, width, height) in synthetic {
            guard let image = makePhoto(width: width, height: height, seed: photos.count) else { continue }
            photos.append(Photo(name: name, image: image, info: nil))
        }
        return photos
    }

    /// 一张带渐变的假照片，用来在没有素材时也能看排版。
    private static func makePhoto(width: Int, height: Int, seed: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let tints: [(CGFloat, CGFloat, CGFloat)] = [
            (0.24, 0.32, 0.42), (0.42, 0.30, 0.24), (0.28, 0.38, 0.30)
        ]
        let tint = tints[seed % tints.count]
        if let gradient = CGGradient(
            colorsSpace: space,
            colors: [
                CGColor(srgbRed: tint.0, green: tint.1, blue: tint.2, alpha: 1),
                CGColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
            ] as CFArray,
            locations: [0, 1]) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: height),
                end: CGPoint(x: width, y: 0),
                options: [])
        }
        return context.makeImage()
    }

    /// 每张底图配的拍摄信息：有真的就用真的，没有就给一组典型的。
    private static func demoInfo(for photo: Photo) -> FrameInfo {
        if let info = photo.info { return info }
        return FrameInfo(
            cameraMake: "Sony", cameraModel: "ILCE-7M4",
            lensModel: "FE 24-70mm F2.8 GM II",
            focalLength: 35, aperture: 2.8, exposureTime: 1.0 / 500, iso: 100,
            captureDate: Date(timeIntervalSince1970: 1_705_312_800))
    }

    private static func frameOptions(template: FrameTemplate, info: FrameInfo) -> LayoutOptions {
        var options = LayoutOptions.defaults(for: .frame)
        options.frameTemplateID = template.id
        options.frameInfo = info
        return options
    }

    /// 同一行字在五个字重下的样子。用来确认变量字体的轴真的吃到了 ——
    /// 取不到轴时五个会一模一样。
    private static func fontStrip() -> CGImage? {
        let sample = "Sony ILCE-7M4 · FE 24-70mm F2.8 · 0123456789"
        var texts: [FrameTextPlacement] = []
        for (index, weight) in FrameWeight.allCases.enumerated() {
            texts.append(FrameTextPlacement(
                string: "\(weight.rawValue)  \(sample)",
                anchorPoint: CGPoint(x: 40, y: CGFloat(60 + index * 96)),
                align: .start,
                pointSize: 44,
                role: .grotesk,
                weight: weight,
                color: .frameInk,
                tracking: 0,
                rotation: 0))
        }
        let plan = LayoutPlan(
            kind: .frame,
            canvasSize: CGSize(width: 1420, height: 560),
            layers: [.solid(
                rect: CGRect(x: 0, y: 0, width: 1420, height: 560),
                color: LayoutColor(red: 0xFF, green: 0xFF, blue: 0xFF))],
            frameTexts: texts)
        return LayoutRenderer.render(plan: plan, sources: [])
    }

    // MARK: - 对照图

    private static func contactSheet(title: String, cells: [(String, CGImage)]) -> CGImage? {
        let columns = 4
        let cellWidth: CGFloat = 520
        let cellHeight: CGFloat = 460
        let captionHeight: CGFloat = 34
        let headerHeight: CGFloat = 56
        let rows = Int(ceil(Double(cells.count) / Double(columns)))
        let width = Int(cellWidth * CGFloat(columns))
        let height = Int(headerHeight + cellHeight * CGFloat(rows)) + 40

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // 翻成左上原点，和渲染层一致。
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

        draw("相框对照 · \(title)", at: CGPoint(x: 24, y: 34), size: 24, color: .white, context: context)

        for (index, cell) in cells.enumerated() {
            let column = index % columns
            let row = index / columns
            let originX = CGFloat(column) * cellWidth + 16
            let originY = headerHeight + CGFloat(row) * cellHeight + 8
            let box = CGRect(
                x: originX, y: originY,
                width: cellWidth - 32, height: cellHeight - captionHeight - 12)
            context.setFillColor(CGColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: 1))
            context.fill(box.insetBy(dx: -6, dy: -6))

            let image = cell.1
            let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let drawn = CGRect(
                x: box.midX - CGFloat(image.width) * scale / 2,
                y: box.midY - CGFloat(image.height) * scale / 2,
                width: CGFloat(image.width) * scale,
                height: CGFloat(image.height) * scale)
            // 上下文是 y 向下的，`draw` 会按 y 向上解释图像 —— 不翻一次就会上下镜像。
            context.saveGState()
            context.translateBy(x: drawn.minX, y: drawn.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: drawn.size))
            context.restoreGState()

            draw(
                cell.0,
                at: CGPoint(x: originX, y: originY + cellHeight - captionHeight + 6),
                size: 15, color: CGColor(srgbRed: 0.75, green: 0.79, blue: 0.86, alpha: 1),
                context: context)
        }
        return context.makeImage()
    }

    private static func draw(
        _ string: String,
        at point: CGPoint,
        size: CGFloat,
        color: CGColor,
        context: CGContext
    ) {
        let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color
        ]
        guard let attributed = CFAttributedStringCreate(
            nil, string as CFString, attributes as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(attributed)
        context.saveGState()
        // 传进来的 y 是「文字顶部」，CoreText 要的是基线，往下让出一个 ascent。
        context.textPosition = CGPoint(x: point.x, y: point.y + size * 0.8)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
