// 生成 App 图标（矢量绘制 → PNG → .icns）。
//
// 设计：Big Sur 风格圆角方形底板（石墨色渐变）+ 一叠照片卡片，
// 最前面的卡片里是一张风景照片 —— 直观表达“照片文件夹浏览器”，
// 并且刻意保持克制，符合设计文档里“Apple 设计语言 × 摄影作品集式克制”的方向。
//
// 小尺寸（≤64px）会自动切换为简化版图形，避免细节在大幅缩小时糊成一团。
//
// 用法：swift Scripts/GenerateIcon.swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources", isDirectory: true)
let iconset = resources.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

// MARK: - 基础工具

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [r / 255, g / 255, b / 255, a])!
}

func gray(_ value: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(),
            components: [value, value, value, alpha])!
}

/// 超椭圆（squircle）路径：|x/a|^n + |y/b|^n = 1，用来近似 macOS 的连续圆角。
func squirclePath(in rect: CGRect, exponent: CGFloat = 5, samples: Int = 1440) -> CGPath {
    let a = rect.width / 2
    let b = rect.height / 2
    let path = CGMutablePath()
    for index in 0...samples {
        let t = CGFloat(index) / CGFloat(samples) * 2 * .pi
        let ct = cos(t)
        let st = sin(t)
        let x = rect.midX + a * copysign(pow(abs(ct), 2 / exponent), ct)
        let y = rect.midY + b * copysign(pow(abs(st), 2 / exponent), st)
        if index == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func linearGradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
               colors: colors as CFArray,
               locations: locations)!
}

extension CGContext {
    func fill(_ path: CGPath, with color: CGColor) {
        saveGState()
        addPath(path)
        setFillColor(color)
        fillPath()
        restoreGState()
    }

    func fill(_ path: CGPath, gradient: CGGradient, from: CGPoint, to: CGPoint) {
        saveGState()
        addPath(path)
        clip()
        drawLinearGradient(gradient, start: from, end: to,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }

    func stroke(_ path: CGPath, color: CGColor, width: CGFloat) {
        saveGState()
        addPath(path)
        setStrokeColor(color)
        setLineWidth(width)
        strokePath()
        restoreGState()
    }

    func fillEllipse(in rect: CGRect, color: CGColor) {
        saveGState()
        setFillColor(color)
        fillEllipse(in: rect)
        restoreGState()
    }

    /// 在给定中心、尺寸、旋转角度下绘制一张“照片卡片”。
    func drawCard(center: CGPoint,
                  size: CGSize,
                  rotation: CGFloat,
                  cornerRadius: CGFloat,
                  fillColor: CGColor,
                  shadowAlpha: CGFloat,
                  draw: (CGRect) -> Void) {
        saveGState()
        translateBy(x: center.x, y: center.y)
        rotate(by: rotation)
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2,
                          width: size.width, height: size.height)
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius,
                          cornerHeight: cornerRadius, transform: nil)
        setShadow(offset: CGSize(width: 0, height: 16), blur: 26,
                  color: rgb(0, 0, 0, shadowAlpha))
        fill(path, with: fillColor)
        setShadow(offset: .zero, blur: 0, color: nil)
        if size.width > 120 { draw(rect) }
        restoreGState()
    }

    /// 卡片内的风景照（天空渐变 + 太阳 + 远近山脊）。
    func drawLandscape(in rect: CGRect, cornerRadius: CGFloat, detail: Bool) {
        let inner = CGPath(roundedRect: rect, cornerWidth: cornerRadius,
                           cornerHeight: cornerRadius, transform: nil)
        saveGState()
        addPath(inner)
        clip()

        // 天空
        let sky = linearGradient([rgb(126, 189, 242), rgb(214, 236, 252)], [0, 1])
        drawLinearGradient(sky,
                           start: CGPoint(x: rect.midX, y: rect.minY),
                           end: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.72),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

        // 太阳（带一点光晕）
        let sunCenter = CGPoint(x: rect.minX + rect.width * 0.70,
                                y: rect.minY + rect.height * 0.26)
        let sunRadius = rect.width * 0.085
        let glow = linearGradient([rgb(255, 214, 130, 0.55), rgb(255, 214, 130, 0)], [0, 1])
        drawRadialGradient(glow,
                           startCenter: sunCenter, startRadius: sunRadius * 0.6,
                           endCenter: sunCenter, endRadius: sunRadius * 3.2,
                           options: [])
        fillEllipse(in: CGRect(x: sunCenter.x - sunRadius, y: sunCenter.y - sunRadius,
                               width: sunRadius * 2, height: sunRadius * 2),
                    color: rgb(255, 210, 120))

        // 远山
        let far = CGMutablePath()
        far.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.72))
        far.addLine(to: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.46))
        far.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.63))
        far.addLine(to: CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY + rect.height * 0.40))
        far.addLine(to: CGPoint(x: rect.minX + rect.width * 0.82, y: rect.minY + rect.height * 0.60))
        far.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.50))
        far.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        far.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        far.closeSubpath()
        fill(far, with: rgb(133, 172, 200))

        // 近山
        let near = CGMutablePath()
        near.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.86))
        near.addLine(to: CGPoint(x: rect.minX + rect.width * 0.30, y: rect.minY + rect.height * 0.56))
        near.addLine(to: CGPoint(x: rect.minX + rect.width * 0.52, y: rect.minY + rect.height * 0.78))
        near.addLine(to: CGPoint(x: rect.minX + rect.width * 0.76, y: rect.minY + rect.height * 0.58))
        near.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.82))
        near.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        near.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        near.closeSubpath()
        fill(near, with: rgb(64, 118, 96))

        // 前景
        let ground = CGMutablePath()
        ground.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        ground.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.93))
        ground.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.88))
        ground.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.94))
        ground.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        ground.closeSubpath()
        fill(ground, with: rgb(45, 86, 71))

        if detail {
            // 一点高光，避免画面发闷
            let sheen = linearGradient([gray(1, 0.16), gray(1, 0)], [0, 1])
            drawLinearGradient(sheen,
                               start: CGPoint(x: rect.minX, y: rect.minY),
                               end: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.5),
                               options: [])
        }

        restoreGState()
        stroke(inner, color: rgb(0, 0, 0, 0.10), width: max(1, rect.width * 0.006))
    }
}

// MARK: - 整体绘制

/// 在 size × size 画布上绘制图标；坐标按 1024 设计稿等比缩放。
/// fullBleed = true：macOS 26 起系统会自己套用图标外形（圆角 + 阴影），
/// 因此图标本身必须是「不透明、铺满整块画布」的方图，否则系统会把图形
/// 当成内容再放进一个灰色底板里（看起来像套了两层）。
/// fullBleed = false：传统 macOS 14/15 风格，自带圆角与阴影、四周留透明边距。
func drawIcon(size: CGFloat, simple: Bool, fullBleed: Bool) -> CGImage? {
    let pixels = Int(size)
    guard let context = CGContext(
        data: nil, width: pixels, height: pixels,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

    // 翻转成左上角原点，方便按设计稿坐标书写
    context.translateBy(x: 0, y: size)
    context.scaleBy(x: size / 1024, y: -size / 1024)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // 底板
    let tileRect = fullBleed
        ? CGRect(x: 0, y: 0, width: 1024, height: 1024)
        : CGRect(x: 100, y: 100, width: 824, height: 824)
    // 现代（fullBleed）版本必须完全不透明：整块画布都铺满渐变，不留任何透明像素。
    let tile: CGPath = fullBleed
        ? CGPath(rect: tileRect, transform: nil)
        : squirclePath(in: tileRect)
    let gradient = linearGradient([rgb(88, 97, 111), rgb(42, 46, 54)], [0, 1])

    if !fullBleed {
        context.setShadow(offset: CGSize(width: 0, height: 16), blur: 28,
                          color: rgb(0, 0, 0, 0.30))
    }
    context.fill(tile, gradient: gradient,
                 from: CGPoint(x: tileRect.midX, y: tileRect.minY),
                 to: CGPoint(x: tileRect.midX, y: tileRect.maxY))
    context.setShadow(offset: .zero, blur: 0, color: nil)

    // 顶部玻璃高光（+ 传统风格额外描一圈细边）
    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.drawLinearGradient(
        linearGradient([gray(1, 0.20), gray(1, 0)], [0, 1]),
        start: CGPoint(x: tileRect.midX, y: tileRect.minY),
        end: CGPoint(x: tileRect.midX, y: tileRect.minY + tileRect.height * 0.55),
        options: [])
    context.restoreGState()
    if !fullBleed {
        context.stroke(tile, color: gray(1, 0.14), width: 3)
    }

    if simple {
        // 简化版：一张卡片 + 一个山形 + 太阳，保证 16pt 下依然可读
        let cardSize = CGSize(width: 520, height: 520)
        let center = CGPoint(x: 512, y: 512)
        context.drawCard(center: center, size: cardSize, rotation: 0,
                         cornerRadius: 104, fillColor: gray(1), shadowAlpha: 0.28) { rect in
            let inset: CGFloat = 38
            let photo = rect.insetBy(dx: inset, dy: inset)
            let photoPath = CGPath(roundedRect: photo, cornerWidth: 60,
                                   cornerHeight: 60, transform: nil)
            context.fill(photoPath, gradient: linearGradient(
                [rgb(126, 189, 242), rgb(214, 236, 252)], [0, 1]),
                         from: CGPoint(x: photo.midX, y: photo.minY),
                         to: CGPoint(x: photo.midX, y: photo.maxY))

            context.saveGState()
            context.addPath(photoPath)
            context.clip()
            let ridge = CGMutablePath()
            ridge.move(to: CGPoint(x: photo.minX, y: photo.maxY))
            ridge.addLine(to: CGPoint(x: photo.minX, y: photo.minY + photo.height * 0.74))
            ridge.addLine(to: CGPoint(x: photo.minX + photo.width * 0.30,
                                      y: photo.minY + photo.height * 0.48))
            ridge.addLine(to: CGPoint(x: photo.minX + photo.width * 0.52,
                                      y: photo.minY + photo.height * 0.70))
            ridge.addLine(to: CGPoint(x: photo.minX + photo.width * 0.76,
                                      y: photo.minY + photo.height * 0.46))
            ridge.addLine(to: CGPoint(x: photo.maxX, y: photo.minY + photo.height * 0.72))
            ridge.addLine(to: CGPoint(x: photo.maxX, y: photo.maxY))
            ridge.closeSubpath()
            context.fill(ridge, with: rgb(72, 138, 110))

            let sunRadius = photo.width * 0.10
            let sunCenter = CGPoint(x: photo.minX + photo.width * 0.75,
                                    y: photo.minY + photo.height * 0.20)
            context.fillEllipse(in: CGRect(x: sunCenter.x - sunRadius,
                                           y: sunCenter.y - sunRadius,
                                           width: sunRadius * 2, height: sunRadius * 2),
                                color: rgb(255, 206, 112))
            context.restoreGState()
        }
    } else {
        // 三张卡片轻微扇形铺开：左右为底衬，中间是主体
        context.drawCard(center: CGPoint(x: 428, y: 520),
                         size: CGSize(width: 400, height: 496),
                         rotation: -.pi / 22,
                         cornerRadius: 34,
                         fillColor: rgb(232, 237, 244),
                         shadowAlpha: 0.22) { _ in }

        context.drawCard(center: CGPoint(x: 596, y: 516),
                         size: CGSize(width: 400, height: 496),
                         rotation: .pi / 22,
                         cornerRadius: 34,
                         fillColor: rgb(203, 213, 226),
                         shadowAlpha: 0.22) { _ in }

        context.drawCard(center: CGPoint(x: 512, y: 512),
                         size: CGSize(width: 486, height: 572),
                         rotation: 0,
                         cornerRadius: 40,
                         fillColor: gray(1),
                         shadowAlpha: 0.34) { rect in
            let inset: CGFloat = 27
            context.drawLandscape(in: rect.insetBy(dx: inset, dy: inset),
                                  cornerRadius: 20, detail: true)
        }
    }

    return context.makeImage()
}

// MARK: - 输出

func write(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "GenerateIcon", code: 1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "GenerateIcon", code: 2)
    }
}

// 模式：
//   默认        → 现代（macOS 26 起）：不透明方图，系统自己套圆角 + 阴影
//   --classic   → 传统（macOS 14/15）：自带圆角与阴影、四周留透明边距
let arguments = CommandLine.arguments
let useClassic = arguments.contains("--classic")
let useFullBleed = !useClassic
let icnsName = useClassic ? "AppIcon-classic.icns" : "AppIcon.icns"
let previewName = useClassic ? "AppIcon-classic-1024.png" : "AppIcon-1024.png"

// 仅用于实验/预览：把 1024 母图写到指定路径
if let index = arguments.firstIndex(of: "--probe"), index + 1 < arguments.count {
    let path = arguments[index + 1]
    guard let image = drawIcon(size: 1024, simple: false, fullBleed: useFullBleed) else {
        print("绘制失败"); exit(1)
    }
    try write(image, to: URL(fileURLWithPath: path))
    print("已写出预览：\(path)（fullBleed=\(useFullBleed)）")
    exit(0)
}

let variants: [(name: String, pixels: CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for variant in variants {
    guard let image = drawIcon(size: variant.pixels, simple: variant.pixels <= 64, fullBleed: useFullBleed) else {
        print("绘制失败：\(variant.name)")
        exit(1)
    }
    try write(image, to: iconset.appendingPathComponent(variant.name))
}

// 1024 预览图（用于 README / 验收）
if let preview = drawIcon(size: 1024, simple: false, fullBleed: useFullBleed) {
    try write(preview, to: resources.appendingPathComponent(previewName))
}

print("已生成图标帧：\(iconset.path)")
print("下一步：iconutil -c icns \"\(iconset.path)\" -o \"\(resources.appendingPathComponent(icnsName).path)\"")
