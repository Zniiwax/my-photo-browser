import CoreFoundation
import CoreGraphics
import Foundation
import PhotoBrowserCore

extension MCPContext {
    static func layoutTools() -> [MCPTool] {
        [
            MCPTool(name: "layout_list", description: "查看排版名称、每组张数、批量规则、参数和相框模板。",
                    properties: [:], required: [], readOnly: true) { _, _ in
                LayoutJob.catalog()
            },
            MCPTool(name: "layout_render",
                    description: "按路径顺序用 PhotoBrowser 排版。成品写入独立目录，返回 files 中每张的 path、uri、尺寸及格式。不会修改原片。先用 layout_list 确认张数和参数。",
                    properties: LayoutJob.properties, required: ["layout", "paths"], readOnly: false) { context, args in
                try await LayoutJob(context: context, args: args).render(context)
            }
        ]
    }
}

private struct LayoutJob {
    private static let maxInputs = 72
    private static let maxSourcePixels = 100_000_000
    private static let maxResultPixels = 100_000_000
    private static let maxBatchPixels = 500_000_000

    // 共用一套范围做参数声明和运行时校验，避免给引擎传递无效尺寸。
    private struct Slider {
        let kind: LayoutKind
        let key: WritableKeyPath<LayoutOptions, CGFloat>
        let bounds: ClosedRange<Double>
        init(_ kind: LayoutKind, _ key: WritableKeyPath<LayoutOptions, CGFloat>, _ bounds: ClosedRange<Double>) {
            self.kind = kind
            self.key = key
            self.bounds = bounds
        }
    }

    private static let sliders: [String: Slider] = [
        "split": Slider(.colorBlockSingle, \.split, 0.2...0.7),
        "inset": Slider(.insetPhoto, \.inset, 0.02...0.12),
        "dim": Slider(.scatterCollage, \.dim, 0...0.7),
        "scatterMargin": Slider(.scatterCollage, \.margin, 0.01...0.10),
        "topRatio": Slider(.threeBand, \.topRatio, 0.1...0.35),
        "midRatio": Slider(.threeBand, \.midRatio, 0...0.3),
        "seamRatio": Slider(.filmstrip, \.seamRatio, 0...0.06),
        "stitchGap": Slider(.stitch, \.stitchGap, 0...40),
        "margin": Slider(.frame, \.frameMarginScale, 0.5...1.8),
        "gap": Slider(.mixedPack, \.packGap, 0...0.05),
        "padding": Slider(.mixedPack, \.packPadding, 0...0.06)
    ]

    private static func info(_ kind: LayoutKind) -> (title: String, keys: [String]) {
        let common = ["ratio", "canvas", "scale"]
        switch kind {
        case .colorBlockSingle: return ("色块 + 单图", common + ["color"])
        case .insetPhoto: return ("内缩单图", common + ["color"])
        case .scatterCollage: return ("散落拼贴（首张为底图）", common + ["seed"])
        case .threeBand: return ("三段式（首张为大图）", common + ["color"])
        case .filmstrip: return ("胶片条", common + ["frames"])
        case .stitch: return ("长图拼接", ["scale"])
        case .frame: return ("相机相框（自动读取 EXIF）", ["template"])
        case .mixedPack: return ("横竖混拼（完整保留比例）", common + ["background", "native"])
        }
    }

    private static func keys(_ kind: LayoutKind) -> [String] {
        ["layout", "paths", "format"] + info(kind).keys + sliders.keys.filter { sliders[$0]?.kind == kind }.sorted()
    }

    private static func maxInputs(for kind: LayoutKind) -> Int {
        let rule = kind.inputRule
        return rule.perInput ? maxInputs : min(maxInputs, rule.maximum ?? maxInputs)
    }

    static var properties: [String: Any] {
        var schema: [String: Any] = [
            "layout": ["type": "string", "enum": LayoutKind.allCases.map(\.rawValue)],
            "paths": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": maxInputs,
                      "description": "排版素材路径，按输入顺序排列，仅照片或 RAW。"],
            "format": ["type": "string", "enum": ExportFormat.allCases.map(\.rawValue), "default": "png"],
            "ratio": ["type": "string", "enum": LayoutOptions.Ratio.allCases.map(\.rawValue)],
            "canvas": ["type": "string", "pattern": "^[0-9]{2,5}[xX][0-9]{2,5}$",
                       "description": "固定画布宽x高，例如 1920x1080，优先于 ratio；再乘 scale。"],
            "scale": ["type": "integer", "enum": LayoutOptions.CanvasScale.allCases.map(\.rawValue), "default": 1],
            "template": ["type": "string", "description": "相机相框模板 ID，见 layout_list。"],
            "color": ["type": "string", "description": "色块、内缩留白或三段式色带 #RRGGBB，默认自动取色。"],
            "seed": ["type": "integer", "minimum": 0, "maximum": 2_147_483_647, "description": "散落拼贴随机种子。"],
            "frames": ["type": "integer", "minimum": 2, "maximum": 5, "description": "胶片条数，不足时按顺序循环。"],
            "background": ["type": "string", "enum": ["black", "white"], "description": "横竖混拼底色，默认黑。"],
            "native": ["type": "boolean", "description": "横竖混拼按原图像素排布，不与固定画布、比例或放大同时使用；沿用 App 解码及画布上限。"]
        ]
        for (name, slider) in sliders {
            schema[name] = ["type": "number", "minimum": slider.bounds.lowerBound,
                            "maximum": slider.bounds.upperBound, "description": info(slider.kind).title]
        }
        return schema
    }

    static func catalog() -> [String: Any] {
        let layouts = LayoutKind.allCases.map { kind -> [String: Any] in
            let rule = kind.inputRule
            return ["id": kind.rawValue, "name": info(kind).title, "minimum": rule.minimum,
                    "maximum": maxInputs(for: kind), "recommended": rule.recommended,
                    "perInput": rule.perInput, "options": keys(kind),
                    "defaultRatio": LayoutOptions.defaults(for: kind).ratio.rawValue]
        }
        let templates = FrameTemplate.builtIn.map { ["id": $0.id, "name": $0.name, "family": $0.family.rawValue] }
        return ["layouts": layouts, "templates": templates, "options": properties,
                "limits": ["sourceLongEdge": LayoutImageLoader.defaultMaxPixelSize,
                           "maxOutputEdge": 16384, "maxOutputPixels": maxResultPixels, "maxBatchPixels": maxBatchPixels]]
    }

    private let kind: LayoutKind
    private let format: ExportFormat
    private let options: LayoutOptions
    private let urls: [URL]

    init(context: MCPContext, args: [String: Any]) throws {
        guard let id = args["layout"] as? String, let layout = LayoutKind(rawValue: id)
        else { throw MCPError("请用 layout_list 中的排版 ID。") }
        guard let paths = args["paths"] as? [String],
              (layout.inputRule.minimum...Self.maxInputs(for: layout)).contains(paths.count)
        else { throw MCPError("\(id) 需要 \(layout.inputRule.minimum)–\(Self.maxInputs(for: layout)) 张照片。") }
        if let key = Set(args.keys).subtracting(Self.keys(layout)).sorted().first {
            throw MCPError("\(id) 不接受参数 \(key)。")
        }
        func string(_ key: String, _ fallback: String) throws -> String {
            guard let raw = args[key] else { return fallback }
            guard let text = raw as? String else { throw MCPError("\(key) 必须是字符串。") }
            return text
        }
        func number(_ key: String, _ bounds: ClosedRange<Double>, integer: Bool = false) throws -> Double {
            guard let value = args[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  bounds.contains(value.doubleValue), !integer || value.doubleValue.rounded() == value.doubleValue
            else { throw MCPError("\(key) 需要 \(bounds) 范围内的\(integer ? "整数" : "数字")。") }
            return value.doubleValue
        }
        guard let encoding = ExportFormat(rawValue: try string("format", "png")) else { throw MCPError("格式应为 png 或 jpg。") }
        var config = LayoutOptions.defaults(for: layout)
        if args["ratio"] != nil {
            guard let ratio = LayoutOptions.Ratio(rawValue: try string("ratio", "")) else { throw MCPError("不支持此画幅。") }
            config.ratio = ratio
        }
        if args["scale"] != nil {
            let scale = Int(try number("scale", 1...4, integer: true))
            guard let value = LayoutOptions.CanvasScale(rawValue: scale) else { throw MCPError("倍率应为 1–4。") }
            config.canvasScale = value
        }
        if args["canvas"] != nil {
            let raw = try string("canvas", "")
            let dimensions = raw.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard raw.count <= 11, dimensions.count == 2, let w = Int(dimensions[0]), let h = Int(dimensions[1]),
                  (16...16384).contains(w), (16...16384).contains(h)
            else { throw MCPError("画布格式为 宽x高，每边 16–16384 像素。") }
            config.canvas = CGSize(width: w, height: h)
        }
        if args["native"] != nil {
            guard let flag = args["native"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID()
            else { throw MCPError("native 必须是布尔值。") }
            config.packNativeSize = flag.boolValue
            if flag.boolValue && (config.canvas != nil || args["ratio"] != nil || config.canvasScale != .x1) {
                throw MCPError("原图混拼请省略固定画布、画幅和倍率。")
            }
        }
        if args["background"] != nil {
            guard let background = LayoutOptions.PackBackground(rawValue: try string("background", ""))
            else { throw MCPError("横竖混拼底色应为 black 或 white。") }
            config.packBackground = background
        }
        if args["template"] != nil {
            let template = try string("template", "")
            guard FrameTemplate.template(id: template) != nil else { throw MCPError("未知相框模板，请用 layout_list 查看。") }
            config.frameTemplateID = template
        }
        if args["color"] != nil {
            guard let color = LayoutColor(hex: try string("color", "")) else { throw MCPError("颜色应为 #RRGGBB。") }
            config.fixedColor = color
        }
        if args["seed"] != nil { config.seed = Int(try number("seed", 0...2_147_483_647, integer: true)) }
        if args["frames"] != nil { config.frames = Int(try number("frames", 2...5, integer: true)) }
        if layout == .filmstrip && config.frames < paths.count { throw MCPError("胶片条数不能少于输入照片数。") }
        for (name, slider) in Self.sliders where args[name] != nil {
            config[keyPath: slider.key] = CGFloat(try number(name, slider.bounds))
        }
        self.urls = try paths.map { path in
            let url = try context.file(path)
            guard SupportedFormats.kind(for: url)?.isStill == true else { throw MCPError("只支持静态照片：\(url.lastPathComponent)") }
            return url
        }
        self.kind = layout
        self.options = config
        self.format = encoding
    }

    // 固定画幅按实际输出边长解码，批量单图逐张释放，避免同时持有 72 份大图。
    private var decodeEdge: Int {
        let cap = LayoutImageLoader.defaultMaxPixelSize
        if kind == .frame || options.packNativeSize { return cap }
        let size = options.canvas ?? options.ratio.pixelSize
        let longEdge = kind == .stitch ? StitchLayout.canvasWidth * 2 :
            (size.map { max($0.width, $0.height) } ?? layoutAutoCanvasLongEdge)
        let requested = max(1024, Int(longEdge * options.canvasScale.multiplier * 1.15))
        let count = kind.inputRule.perInput ? 1 : urls.count
        return min(cap, requested, Int(sqrt(Double(Self.maxSourcePixels / count))))
    }

    private func load(_ group: [URL]) throws -> [CGImage] {
        var remaining = Self.maxSourcePixels
        return try group.map { url in
            try Task.checkCancellation()
            guard let size = MediaMetadataReader.readImageSync(url: url).pixelSize,
                  max(size.width, size.height) <= 32768, size.width * size.height <= 200_000_000,
                  let image = LayoutImageLoader.load(url: url, maxPixelSize: decodeEdge)
            else { throw MCPError("无法解码或尺寸过大：\(url.lastPathComponent)") }
            remaining -= image.width * image.height
            guard remaining >= 0 else { throw MCPError("原图批次过大，请减少照片数量或使用固定画幅。") }
            return image
        }
    }

    func render(_ context: MCPContext) async throws -> [String: Any] {
        let directory = try context.outputFolder().appendingPathComponent(UUID().uuidString, isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let timestamp = Date()
        var completed = false
        defer {
            // 只有本次独占的新目录可能被清理，不接收外部输出路径。
            if !completed { try? manager.removeItem(at: directory) }
        }
        let groups = kind.inputRule.perInput ? urls.map { [$0] } : [urls]
        var files: [[String: Any]] = []
        var budget = Self.maxBatchPixels
        for group in groups {
            var config = options
            if kind == .frame, let source = group.first, let media = SupportedFormats.kind(for: source) {
                config.frameInfo = FrameInfo(await MediaMetadataReader.loadDetails(url: source, kind: media))
            }
            let file = try autoreleasepool { () throws -> [String: Any] in
                let photos = try load(group)
                guard let plan = LayoutPlanner.plan(kind: kind, options: config, sources: photos)
                else { throw MCPError("生成排版方案失败。") }
                guard (1...16384).contains(plan.width), (1...16384).contains(plan.height),
                      plan.width * plan.height <= min(budget, Self.maxResultPixels)
                else { throw MCPError("成品过大，请缩小画布、降低倍率或分批导出。") }
                budget -= plan.width * plan.height
                try Task.checkCancellation()
                guard let image = LayoutRenderer.render(plan: plan, sources: photos),
                      let data = LayoutExporter.data(image, format: format)
                else { throw MCPError("排版渲染或编码失败。") }
                let name = ExportNaming.fileName(name: Self.info(kind).title, date: timestamp,
                                                index: groups.count > 1 ? files.count + 1 : nil, format: format)
                let url = directory.appendingPathComponent(name)
                try data.write(to: url, options: .withoutOverwriting)
                var item = context.reference(url)
                item["width"] = image.width
                item["height"] = image.height
                item["bytes"] = data.count
                item["mimeType"] = format == .png ? "image/png" : "image/jpeg"
                item["notes"] = plan.notes.map { String(describing: $0) }
                return item
            }
            files.append(file)
        }
        completed = true
        var result: [String: Any] = ["layout": kind.rawValue, "format": format.rawValue,
                                     "files": files, "directory": context.reference(directory)]
        if kind == .mixedPack {
            result["background"] = options.packBackground.rawValue
            result["native"] = options.packNativeSize
        }
        if let template = options.frameTemplateID { result["template"] = template }
        return result
    }
}
