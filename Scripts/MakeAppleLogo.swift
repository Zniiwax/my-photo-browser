// 生成苹果标志：把系统字体里的  字形（U+F8FF）栅格成 PNG。
//
// 为什么要这么绕：这个字形就是苹果自己画的矢量标 —— 形状最准，也不用往
// 仓库里塞第三方重画的图。代价是只能在 macOS 上**生成**；生成出来的 PNG
// 随包分发，运行时并不依赖系统字体。
//
// 输出紧贴墨迹裁边（不留透明内边距）。别的标志的 PNG 就是各自 SVG 的画布大小，
// 而系统字形的默认边距很大，不裁的话标志会看着比同尺寸的图标小一圈。
//
// 用法：swift Scripts/MakeAppleLogo.swift
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Foundation

/// 私有使用区的苹果字形。系统字体（SF Pro）里有，其它字体里没有。
let appleGlyphCode: UniChar = 0xF8FF
/// 跟其它标志一致：输出高度 600px。
let targetHeight: CGFloat = 600

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()   // Scripts/
    .deletingLastPathComponent()   // 项目根目录
let output = root
    .appendingPathComponent("Sources/PhotoBrowserCore/Resources/Logos/apple/symbol.png")

func fail(_ message: String) -> Never {
    print("生成失败：\(message)")
    exit(1)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

// ── 1. 在够大的画布上画一次 ──

let probe = 2000
guard let probeFont = CTFontCreateUIFontForLanguage(.system, 1500, nil) else {
    fail("拿不到系统字体")
}

var character: [UniChar] = [appleGlyphCode]
var glyph = [CGGlyph](repeating: 0, count: 1)
guard CTFontGetGlyphsForCharacters(probeFont, &character, &glyph, 1) else {
    fail("系统字体里没有 U+F8FF 这个字形（非 macOS 的系统字体都会缺）")
}

guard let context = CGContext(
    data: nil, width: probe, height: probe,
    bitsPerComponent: 8, bytesPerRow: probe * 4, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fail("建不出位图上下文")
}
context.setShouldAntialias(true)
context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
var origin = CGPoint(x: 250, y: 250)
CTFontDrawGlyphs(probeFont, &glyph, &origin, 1, context)
guard let drawn = context.makeImage() else { fail("取不出图像") }

// ── 2. 找墨迹范围 ──

guard let data = context.data else { fail("读不到位图") }
let buffer = data.assumingMemoryBound(to: UInt8.self)
var minX = probe, minY = probe, maxX = -1, maxY = -1
for y in 0..<probe {
    let row = y * context.bytesPerRow
    for x in 0..<probe where buffer[row + x * 4 + 3] > 8 {
        if x < minX { minX = x }
        if x > maxX { maxX = x }
        if y < minY { minY = y }
        if y > maxY { maxY = y }
    }
}
guard maxX > minX, maxY > minY else { fail("字形是空的") }

// 位图的第一行是图像顶部，CGImage 的裁剪坐标也是这样，方向一致。
let inkWidth = maxX - minX + 1
let inkHeight = maxY - minY + 1
guard let ink = drawn.cropping(to: CGRect(x: minX, y: minY, width: inkWidth, height: inkHeight)) else {
    fail("裁不出墨迹")
}

// ── 3. 缩到目标高度并写文件 ──

let height = Int(targetHeight)
let width = max(1, Int((targetHeight * CGFloat(inkWidth) / CGFloat(inkHeight)).rounded()))
guard let out = CGContext(
    data: nil, width: width, height: height,
    bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fail("建不出输出上下文")
}
out.interpolationQuality = .high
out.setShouldAntialias(true)
out.draw(ink, in: CGRect(x: 0, y: 0, width: width, height: height))
guard let image = out.makeImage() else { fail("缩放失败") }

try? FileManager.default.createDirectory(
    at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
let destination = CGImageDestinationCreateWithURL(
    output as CFURL, UTType.png.identifier as CFString, 1, nil)
guard let destination else { fail("写不出文件") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fail("PNG 编码失败") }

let attributes = try? FileManager.default.attributesOfItem(atPath: output.path)
let byteCount = (attributes?[.size] as? NSNumber)?.intValue ?? 0
print("已生成 \(output.path)")
print(String(
    format: "  %d×%d  aspect=%.3f  %d KB",
    width, height, Double(width) / Double(height), byteCount / 1024))
