// 把相机品牌的 SVG 渲染成 PNG，供相框在运行时使用。
//
// 为什么不运行时直接读 SVG：CoreGraphics / CoreText 不认 SVG，只有 AppKit 的
// NSImage 认。而排版引擎在 PhotoBrowserCore 层，不该为了几个图标把 AppKit 拖进去。
// 所以在构建期转一次，运行时只读 PNG。
//
// 用法：swift Scripts/ConvertLogos.swift
import AppKit
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // Scripts/
    .deletingLastPathComponent()   // 项目根目录
let logosDirectory = root.appendingPathComponent("Sources/PhotoBrowserCore/Resources/Logos")

/// 输出高度。相框里图标高度约是照片短边的 5–8%，6000px 的照片也就 300–500px，
/// 800 留足余量。
let targetHeight: CGFloat = 600

let fileManager = FileManager.default
guard let enumerator = fileManager.enumerator(
    at: logosDirectory, includingPropertiesForKeys: nil) else {
    print("找不到 \(logosDirectory.path)")
    exit(1)
}

var converted = 0
var failed: [String] = []

for case let url as URL in enumerator where url.pathExtension.lowercased() == "svg" {
    let name = url.lastPathComponent
    guard let image = NSImage(contentsOf: url) else {
        failed.append(name)
        continue
    }

    let size = image.size
    guard size.width > 0, size.height > 0 else {
        failed.append(name)
        continue
    }
    let height = targetHeight
    let width = max(1, (height * size.width / size.height).rounded())

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width), pixelsHigh: Int(height),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: rep) else {
        failed.append(name)
        continue
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    // 透明底；SVG 自己的颜色保留（单色标在渲染时按 alpha 染色，带色标直接用）
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        failed.append(name)
        continue
    }
    let out = url.deletingPathExtension().appendingPathExtension("png")
    do {
        try png.write(to: out)
        converted += 1
        print(String(format: "  %@  → %d×%d  %.1f KB",
                     name, Int(width), Int(height), Double(png.count) / 1024))
    } catch {
        failed.append(name)
    }
}

print("")
print("转换完成：\(converted) 个")
if !failed.isEmpty { print("失败：\(failed.joined(separator: ", "))") }
