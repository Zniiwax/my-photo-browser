import Foundation
import CoreGraphics
import CoreText
import PhotoBrowserCore

/// 无界面自检：`PhotoBrowser --selftest-sticker <手写图> [照片文件夹]`
///
/// 走一遍「原图 → 本地抠图 → 上色 → 贴进相框」，把几个摆法出成对照图。
/// 不联网、不需要任何 provider —— 输入就是一张白底黑字的手写图。
enum StickerSelfTest {

    /// 一个摆放用例。
    private struct Case {
        let label: String
        let template: String
        let anchor: FrameAnchor
        let tint: LayoutColor
        let size: CGFloat

        /// 文件名里用的短标签。
        var tag: String {
            label.replacingOccurrences(of: " · ", with: "-")
                .replacingOccurrences(of: " ", with: "")
        }
    }

    static func run(stickerPath: String, folderPath: String?) -> Never {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserStickerSelfTest", isDirectory: true)
        print("手写贴纸自检 · 输入：\(stickerPath)")
        print("输出目录：\(output.path)")

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await execute(stickerPath: stickerPath, folderPath: folderPath, output: output)
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }

    private static func execute(stickerPath: String, folderPath: String?, output: URL) async {
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let inputURL = URL(fileURLWithPath: stickerPath)
        guard let raw = LayoutImageLoader.load(url: inputURL, maxPixelSize: 4096) else {
            print("读不到手写图：\(stickerPath)")
            return
        }
        let started = Date()
        guard let matted = HandwritingMatte.matte(raw) else {
            print("抠图失败：整页没有墨迹（图选错了？）")
            return
        }
        let elapsed = Date().timeIntervalSince(started)
        let aspect = HandwritingMatte.aspect(of: matted)
        print("原图 \(raw.width)×\(raw.height) → 抠图后 \(matted.width)×\(matted.height)"
            + "（宽高比 \(String(format: "%.2f", aspect))，耗时 \(String(format: "%.0f", elapsed * 1000))ms）")

        let photo = await loadPhoto(folderPath: folderPath)
        print("底图：\(photo.name) \(photo.image.width)×\(photo.image.height)")
        print("")

        let cases: [Case] = [
            Case(label: "压在照片右下 · 白", template: "overlay-stack",
                 anchor: .over(.end, .at(0.90), inset: 0.055), tint: .white, size: 0.055),
            Case(label: "压在照片顶中 · 白", template: "overlay-top",
                 anchor: .over(.center, .at(0.24)), tint: .white, size: 0.05),
            Case(label: "大留白右下 · 墨", template: "border-stack",
                 anchor: .bottom(.end, .center, inset: 0.06), tint: .frameInk, size: 0.055),
            Case(label: "信息条居中 · 墨", template: "bar-id",
                 anchor: .bottom(.center, .center, inset: 0.05), tint: .frameInk, size: 0.05),
            Case(label: "留白右上 · 墨", template: "margin-tb",
                 anchor: .top(.end, .center, inset: 0.05), tint: .frameInk, size: 0.05),
            Case(label: "大留白左下 · 墨", template: "corner-vert",
                 anchor: .bottom(.start, .center, inset: 0.05), tint: .frameInk, size: 0.045),
            Case(label: "压在照片右下 · 金", template: "overlay-stack",
                 anchor: .over(.end, .at(0.90), inset: 0.055),
                 tint: LayoutColor(red: 0xD4, green: 0xAF, blue: 0x37), size: 0.055)
        ]

        var cells: [(String, CGImage)] = []
        if let preview = previewCard(raw: raw, matted: matted) {
            cells.append(("原图 → 抠图（贴在浅灰底上看 alpha）", preview))
        }

        var info = FrameInfo(
            cameraMake: "SONY", cameraModel: "ILCE-7M4",
            lensModel: "FE 24-70mm F2.8 GM II", focalLength: 35, aperture: 2.8,
            exposureTime: 1.0 / 500, iso: 100,
            captureDate: Date(timeIntervalSince1970: 1_705_312_800))
        if let real = photo.info, !real.isEmpty { info = real }

        for item in cases {
            var options = LayoutOptions.defaults(for: .frame)
            options.frameTemplateID = item.template
            options.frameInfo = info
            options.sticker = LayoutSticker(
                id: "手写贴纸", aspect: aspect,
                anchor: item.anchor, size: item.size, tint: item.tint)
            guard let plan = LayoutPlanner.plan(
                    kind: .frame, options: options, sources: [photo.image]),
                  let rendered = LayoutRenderer.render(
                    plan: plan, sources: [photo.image], stickers: ["手写贴纸": matted])
            else {
                print("✗ \(item.label)：渲染失败")
                continue
            }
            let issues = FrameAudit.issues(
                template: FrameTemplate.template(id: item.template)!, plan: plan)
            if !issues.isEmpty {
                print("✗ \(item.label)：\(issues.map(\.detail).joined(separator: "；"))")
            }
            let name = "\(item.template)-\(item.tag)"
            _ = try? LayoutExporter.writePNG(rendered, to: output.appendingPathComponent("\(name).png"))
            cells.append((item.label, rendered))
            print("✓ \(item.label) → \(Int(plan.canvasSize.width))×\(Int(plan.canvasSize.height))  \(name).png")
        }

        if let sheet = contactSheet(cells: cells) {
            let url = output.appendingPathComponent("对照-手写贴纸.png")
            _ = try? LayoutExporter.writePNG(sheet, to: url)
            print("")
            print("对照图：\(url.path)")
        }
    }

    // MARK: - 素材

    private struct Photo {
        let name: String
        let image: CGImage
        let info: FrameInfo?
    }

    /// 优先用给定文件夹里第一张读得出来的照片，没有就现造一张。
    private static func loadPhoto(folderPath: String?) async -> Photo {
        if let folderPath {
            let scanner = MediaScanner(includeVideos: false, batchSize: 32)
            for await event in scanner.scan(folder: URL(fileURLWithPath: folderPath, isDirectory: true)) {
                guard case .batch(let items) = event else { continue }
                for item in items where item.kind == .photo {
                    guard let image = LayoutImageLoader.load(url: item.url, maxPixelSize: 1800) else { continue }
                    let details = await MediaMetadataReader.loadDetails(
                        url: item.url, kind: item.kind,
                        fileSize: item.fileSize, fileDate: item.fileDate)
                    let info = FrameInfo(details)
                    return Photo(name: item.fileName, image: image, info: info.isEmpty ? nil : info)
                }
            }
        }
        // 兜底：一张渐变假照片，形状按 3:2。
        let width = 1800, height = 1200
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            colors: [
                CGColor(srgbRed: 0.20, green: 0.26, blue: 0.34, alpha: 1),
                CGColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
            ] as CFArray,
            locations: [0, 1]) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: height),
                end: CGPoint(x: width, y: 0), options: [])
        }
        return Photo(name: "（自造底图）", image: context.makeImage()!, info: nil)
    }

    // MARK: - 对照图

    /// 左边原图、右边抠图结果（垫在浅灰卡片上，不然黑字在深底上看不见）。
    private static func previewCard(raw: CGImage, matted: CGImage) -> CGImage? {
        let width = 1040, height = 460
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        func draw(_ image: CGImage, in box: CGRect, onLight: Bool) {
            context.setFillColor(onLight
                ? CGColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1)
                : CGColor(srgbRed: 0.97, green: 0.97, blue: 0.97, alpha: 1))
            context.fill(box)
            let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            let target = CGRect(
                x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                width: size.width, height: size.height)
            context.saveGState()
            context.translateBy(x: target.minX, y: target.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: target.size))
            context.restoreGState()
        }

        draw(raw, in: CGRect(x: 20, y: 20, width: 480, height: 380), onLight: false)
        draw(matted, in: CGRect(x: 540, y: 20, width: 480, height: 380), onLight: true)
        return context.makeImage()
    }

    private static func contactSheet(cells: [(String, CGImage)]) -> CGImage? {
        let columns = 2
        let cellWidth: CGFloat = 700
        let cellHeight: CGFloat = 560
        let captionHeight: CGFloat = 30
        let rows = Int(ceil(Double(cells.count) / Double(columns)))
        let width = Int(cellWidth * CGFloat(columns))
        let height = Int(cellHeight * CGFloat(rows)) + 40
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

        for (index, cell) in cells.enumerated() {
            let column = index % columns
            let row = index / columns
            let originX = CGFloat(column) * cellWidth + 14
            let originY = CGFloat(row) * cellHeight + 10
            let box = CGRect(
                x: originX, y: originY,
                width: cellWidth - 28, height: cellHeight - captionHeight - 14)
            let image = cell.1
            let scale = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let target = CGRect(
                x: box.midX - CGFloat(image.width) * scale / 2,
                y: box.midY - CGFloat(image.height) * scale / 2,
                width: CGFloat(image.width) * scale,
                height: CGFloat(image.height) * scale)
            context.saveGState()
            context.translateBy(x: target.minX, y: target.maxY)
            context.scaleBy(x: 1, y: -1)
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: target.size))
            context.restoreGState()

            let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 16, nil)
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: CGColor(srgbRed: 0.78, green: 0.81, blue: 0.86, alpha: 1)
            ]
            if let attributed = CFAttributedStringCreate(
                nil, cell.0 as CFString, attributes as CFDictionary) {
                context.textPosition = CGPoint(x: originX, y: originY + cellHeight - 12)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }
        }
        return context.makeImage()
    }

}
