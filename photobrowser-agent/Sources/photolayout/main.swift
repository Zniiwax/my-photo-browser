import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import PhotoBrowserCore

// photolayout — PhotoBrowser 排版引擎的命令行入口。
//
// 只做一件事：把照片交给 PhotoBrowserCore 的规划/渲染/导出三件套，落成文件。
// 供 resolve-agent 的图集管道调用，所以参数尽量少、输出尽量可预测。

// MARK: - 参数

struct Args {
    var photos: [String] = []
    var out: String = "."
    var layout: LayoutKind = .frame
    var template: String?
    var ratio: LayoutOptions.Ratio = .auto
    var canvas: CGSize?
    var scale: LayoutOptions.CanvasScale = .x1
    var marginScale: CGFloat = 1
    var maxPixel: Int = 6144
    var format: ExportFormat = .jpg
    var listOnly: Bool = false
    var quiet: Bool = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(("ERROR: " + message + "\n").data(using: .utf8)!)
    exit(2)
}

func parseRatio(_ raw: String) -> LayoutOptions.Ratio? {
    LayoutOptions.Ratio(rawValue: raw)
}

func parseCanvas(_ raw: String) -> CGSize? {
    let parts = raw.lowercased().split(separator: "x")
    guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else {
        return nil
    }
    return CGSize(width: w, height: h)
}

func parseArgs() -> Args {
    var args = Args()
    var rest = Array(CommandLine.arguments.dropFirst())
    var i = 0

    func next(_ flag: String) -> String {
        i += 1
        guard i < rest.count else { fail("\(flag) needs a value") }
        return rest[i]
    }

    while i < rest.count {
        let a = rest[i]
        switch a {
        case "--photos":
            args.photos.append(contentsOf: next(a).split(separator: ",").map(String.init))
        case "--out":
            args.out = next(a)
        case "--layout":
            let raw = next(a)
            guard let kind = LayoutKind(rawValue: raw) else {
                fail("unknown layout \(raw); try --list")
            }
            args.layout = kind
        case "--template":
            args.template = next(a)
        case "--ratio":
            let raw = next(a)
            guard let r = parseRatio(raw) else {
                fail("unknown ratio \(raw); use auto|3:4|4:5|1:1|16:9|9:16")
            }
            args.ratio = r
        case "--canvas":
            let raw = next(a)
            guard let c = parseCanvas(raw) else { fail("--canvas wants WxH, e.g. 3840x2160") }
            args.canvas = c
        case "--scale":
            let raw = next(a)
            guard let n = Int(raw), let s = LayoutOptions.CanvasScale(rawValue: n) else {
                fail("--scale wants 1|2|3|4")
            }
            args.scale = s
        case "--margin":
            let raw = next(a)
            guard let v = Double(raw) else { fail("--margin wants a number") }
            args.marginScale = CGFloat(v)
        case "--max-pixel":
            let raw = next(a)
            guard let v = Int(raw) else { fail("--max-pixel wants an integer") }
            args.maxPixel = v
        case "--format":
            let raw = next(a)
            guard let f = ExportFormat(rawValue: raw) else { fail("--format wants png|jpg") }
            args.format = f
        case "--list":
            args.listOnly = true
        case "--quiet":
            args.quiet = true
        case "-h", "--help":
            print(usage)
            exit(0)
        default:
            if a.hasPrefix("--") { fail("unknown flag \(a)") }
            args.photos.append(a)
        }
        i += 1
    }
    return args
}

let usage = """
photolayout — PhotoBrowser 排版引擎的命令行入口

  photolayout --photos a.jpg,b.jpg --layout frame --template bar-exif --out DIR
  photolayout --list                         列出排版与相框模板

常用参数
  --photos   逗号分隔的图片路径，可重复；也可直接跟位置参数
  --layout   color-block-single|inset-photo|scatter-collage|three-band|
             filmstrip|stitch|frame|mixed-pack      （默认 frame）
  --template 相框模板 id（仅 --layout frame）；--list 可查
  --ratio    auto|3:4|4:5|1:1|16:9|9:16
  --canvas   WxH，覆盖 --ratio
  --scale    1|2|3|4 画布倍率
  --margin   相框留白倍数（默认 1）
  --format   png|jpg（默认 jpg）
  --out      输出目录
"""

// MARK: - EXIF

func readFrameInfo(_ url: URL) -> FrameInfo {
    var info = FrameInfo()
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
    else { return info }

    if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
        info.cameraMake = (tiff[kCGImagePropertyTIFFMake] as? String)?
            .trimmingCharacters(in: .whitespaces)
        info.cameraModel = (tiff[kCGImagePropertyTIFFModel] as? String)?
            .trimmingCharacters(in: .whitespaces)
    }
    if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
        if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
            info.lensModel = lens
        }
        info.aperture = exif[kCGImagePropertyExifFNumber] as? Double
        info.exposureTime = exif[kCGImagePropertyExifExposureTime] as? Double
        info.focalLength = exif[kCGImagePropertyExifFocalLength] as? Double
        info.focalLength35 = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double
        if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArray.first {
            info.iso = iso
        }
        if let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy:MM:dd HH:mm:ss"
            fmt.locale = Locale(identifier: "en_US_POSIX")
            info.captureDate = fmt.date(from: raw)
        }
    }
    return info
}

// MARK: - 运行

let args = parseArgs()

if args.listOnly {
    print("layouts:")
    for kind in LayoutKind.allCases {
        let rule = kind.inputRule
        let maxText = rule.maximum.map(String.init) ?? "∞"
        print("  \(kind.rawValue.padding(toLength: 20, withPad: " ", startingAt: 0)) "
              + "\(rule.perInput ? "1:1" : "N:1")  张数 \(rule.minimum)–\(maxText)")
    }
    print("\nframe templates (\(FrameTemplate.builtIn.count)):")
    for t in FrameTemplate.builtIn {
        print("  \(t.id.padding(toLength: 18, withPad: " ", startingAt: 0)) "
              + "[\(t.family.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0))] \(t.name)")
    }
    exit(0)
}

guard !args.photos.isEmpty else { fail("no photos; pass --photos or --help") }

let outDir = URL(fileURLWithPath: args.out, isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// 载入照片
var urls: [URL] = []
var images: [CGImage] = []
var infos: [FrameInfo] = []
for path in args.photos {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path) else {
        fail("missing file \(path)")
    }
    guard let img = LayoutImageLoader.load(url: url, maxPixelSize: args.maxPixel) else {
        fail("could not decode \(path)")
    }
    urls.append(url)
    images.append(img)
    infos.append(readFrameInfo(url))
}

func makeOptions(info: FrameInfo?) -> LayoutOptions {
    var o = LayoutOptions.defaults(for: args.layout)
    o.ratio = args.ratio
    o.canvas = args.canvas
    o.canvasScale = args.scale
    o.frameMarginScale = args.marginScale
    if args.layout == .frame {
        o.frameTemplateID = args.template ?? FrameTemplate.builtIn.first?.id
        o.frameInfo = info
    }
    return o
}

var written: [String] = []

if args.layout.inputRule.perInput {
    // 每张各出一张
    for (i, img) in images.enumerated() {
        let opts = makeOptions(info: infos[i])
        guard let plan = LayoutPlanner.plan(kind: args.layout, options: opts, sources: [img]),
              let rendered = LayoutRenderer.render(plan: plan, sources: [img])
        else {
            fail("plan/render failed for \(urls[i].lastPathComponent)")
        }
        let base = urls[i].deletingPathExtension().lastPathComponent
        let name = String(format: "%03d_%@.%@", i + 1, base, args.format.fileExtension)
        let dest = outDir.appendingPathComponent(name)
        let data = args.format == .png
            ? LayoutExporter.pngData(rendered)
            : LayoutExporter.jpegData(rendered, quality: args.format.jpegQuality)
        guard let data else { fail("encode failed for \(name)") }
        try data.write(to: dest)
        written.append(name)
        if !args.quiet {
            print("\(name)\t\(rendered.width)x\(rendered.height)\t\(data.count) bytes")
        }
    }
} else {
    // 一组出一张
    let opts = makeOptions(info: infos.first)
    guard let plan = LayoutPlanner.plan(kind: args.layout, options: opts, sources: images),
          let rendered = LayoutRenderer.render(plan: plan, sources: images)
    else { fail("plan/render failed for layout \(args.layout.rawValue)") }
    let name = "layout.\(args.format.fileExtension)"
    let dest = outDir.appendingPathComponent(name)
    let data = args.format == .png
        ? LayoutExporter.pngData(rendered)
        : LayoutExporter.jpegData(rendered, quality: args.format.jpegQuality)
    guard let data else { fail("encode failed") }
    try data.write(to: dest)
    written.append(name)
    if !args.quiet {
        print("\(name)\t\(rendered.width)x\(rendered.height)\t\(data.count) bytes")
    }
}

// 给调用方（Python 管道）一个稳定的机读结果
let summary: [String: Any] = [
    "layout": args.layout.rawValue,
    "template": args.template ?? "",
    "out": outDir.path,
    "files": written
]
if let json = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]),
   let text = String(data: json, encoding: .utf8) {
    FileHandle.standardError.write(("RESULT " + text + "\n").data(using: .utf8)!)
}
