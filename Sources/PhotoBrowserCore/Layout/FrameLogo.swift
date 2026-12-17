import Foundation
import CoreGraphics
import ImageIO

/// 品牌标志的形态。
public enum FrameLogoKind: String, Sendable, CaseIterable {
    /// 图标（徕卡红点、哈苏的 H）。
    case symbol
    /// 字标（NIKON / Canon 那行字）。
    case wordmark
    /// 图标 + 字标的组合。
    case lockup

    /// 找不到指定形态时的偏好顺序：组合 → 字标 → 图标。
    public var fallbackOrder: [FrameLogoKind] {
        switch self {
        case .lockup: return [.lockup, .wordmark, .symbol]
        case .wordmark: return [.wordmark, .lockup, .symbol]
        case .symbol: return [.symbol, .lockup, .wordmark]
        }
    }
}

/// 品牌标志的一个变体。
public struct FrameLogoVariant: Sendable, Equatable {
    public let id: String
    public let kind: FrameLogoKind
    /// 资源路径（不含扩展名），相对 Logos 目录，例如 `hasselblad/symbol`。
    public let asset: String
    /// 宽高比，用来按高度算宽度。
    public let aspect: CGFloat
    /// 高度倍数：把「方形标志」和「宽扁字标」归一化到同一视觉重量，
    /// 所以模板里一个 size 就能适配所有品牌的标志。
    public let heightFactor: CGFloat
    /// 保留原色，不染色（徕卡红点那种标志色不能改）。
    public let colorLocked: Bool
    /// 这个变体自带的标志色（佳能红、索尼 α 橙、理光玫红）。
    /// 模板没指定颜色时用它，指定了就听模板的。
    public let color: LayoutColor?
    /// 这个变体专属的机型关键词。机型号命中时优先用它
    /// （Insta360 的 Luna Ultra 联名标）。
    public let models: [String]
    /// 这个变体自身已经含了哪些信息，模板里对应的文字行要抑制掉，
    /// 免得同一件事写两遍（联名标里已经有机型名）。值是 `FrameToken` 的原始文本。
    public let covers: [String]

    public init(
        id: String,
        kind: FrameLogoKind,
        asset: String,
        aspect: CGFloat,
        heightFactor: CGFloat,
        colorLocked: Bool,
        color: LayoutColor? = nil,
        models: [String] = [],
        covers: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.asset = asset
        self.aspect = aspect
        self.heightFactor = heightFactor
        self.colorLocked = colorLocked
        self.color = color
        self.models = models
        self.covers = covers
    }
}

/// 一个相机品牌。
public struct FrameBrand: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// 品牌标志色，用于中性模板下的染色。
    public let accent: LayoutColor?
    public let variants: [FrameLogoVariant]

    public func variant(kind: FrameLogoKind) -> FrameLogoVariant? {
        for candidate in kind.fallbackOrder {
            if let found = variants.first(where: { $0.kind == candidate }) { return found }
        }
        return nil
    }

    /// 严格模式下只认指定形态，不做降级。
    public func variant(strict kind: FrameLogoKind) -> FrameLogoVariant? {
        variants.first { $0.kind == kind }
    }

    /// 挑一个变体。优先级：机型专属变体 → 模板点名的变体 → 形态降级。
    public func variant(
        named variantID: String?,
        kind: FrameLogoKind,
        strict: Bool,
        cameraModel: String?
    ) -> FrameLogoVariant? {
        if let cameraModel = cameraModel?.lowercased() {
            let matched = variants.first { variant in
                variant.models.contains { cameraModel.contains($0.lowercased()) }
            }
            if let matched { return matched }
        }
        if let variantID, let named = variants.first(where: { $0.id == variantID }) {
            return named
        }
        return strict ? variant(strict: kind) : variant(kind: kind)
    }
}

/// 品牌标志库：清单 + 各变体的宽高比（从图片头部读，不解码像素）。
public struct FrameLogoRegistry: Sendable {

    public let brands: [FrameBrand]
    /// EXIF 的 make（小写子串）→ 品牌 id。
    private let matchTable: [(needle: String, brandID: String)]
    private let brandByID: [String: FrameBrand]

    public static let bundled = LayoutResources.bundle.map { FrameLogoRegistry(bundle: $0) }
        ?? FrameLogoRegistry(brands: [], match: [:])

    public init(brands: [FrameBrand], match: [String: String]) {
        self.brands = brands
        self.brandByID = Dictionary(brands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // 长的关键词优先：「panasonic」要赢过「lumix」这类重叠。
        self.matchTable = match
            .map { (needle: $0.key.lowercased(), brandID: $0.value) }
            .sorted { $0.needle.count > $1.needle.count }
    }

    /// 从随包资源里读清单。
    public init(bundle: Bundle) {
        guard let manifestURL = bundle.url(
                forResource: "logos", withExtension: "json", subdirectory: "Logos"),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            self.init(brands: [], match: [:])
            return
        }

        let brands = manifest.logos.map { entry -> FrameBrand in
            FrameBrand(
                id: entry.id,
                name: entry.name,
                accent: entry.accent.flatMap { LayoutColor(hex: $0) },
                variants: entry.variants.map { variant in
                    // 清单里写的是 .svg，运行时读的是构建期转好的 .png
                    let asset = variant.file.hasSuffix(".svg")
                        ? String(variant.file.dropLast(4))
                        : variant.file
                    return FrameLogoVariant(
                        id: variant.id,
                        kind: FrameLogoKind(rawValue: variant.kind) ?? .wordmark,
                        asset: asset,
                        aspect: Self.aspect(
                            ofAsset: asset, bundle: bundle,
                            fallback: CGFloat(variant.aspect ?? 3)),
                        heightFactor: CGFloat(variant.h ?? 1),
                        colorLocked: variant.colorLocked ?? false,
                        color: variant.color.flatMap { LayoutColor(hex: $0) },
                        models: variant.models ?? [],
                        covers: variant.covers ?? [])
                })
        }
        self.init(brands: brands, match: manifest.match)
    }

    /// 按 EXIF 的厂商字段找品牌。
    public func brand(forCameraMake make: String?) -> FrameBrand? {
        guard let make = make?.lowercased(), !make.isEmpty else { return nil }
        for entry in matchTable where make.contains(entry.needle) {
            return brandByID[entry.brandID]
        }
        return nil
    }

    public func brand(id: String) -> FrameBrand? { brandByID[id] }

    /// 读图片头部拿宽高比 —— 只解头部，不解码像素。
    static func aspect(ofAsset asset: String, bundle: Bundle, fallback: CGFloat) -> CGFloat {
        let directory = "Logos/" + (asset as NSString).deletingLastPathComponent
        let name = (asset as NSString).lastPathComponent
        guard let url = bundle.url(forResource: name, withExtension: "png", subdirectory: directory),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return fallback }
        return CGFloat(width / height)
    }

    // MARK: - 清单

    private struct Manifest: Decodable {
        struct Entry: Decodable {
            struct Variant: Decodable {
                let id: String
                let kind: String
                let file: String
                let aspect: Double?
                let h: Double?
                let colorLocked: Bool?
                let color: String?
                let models: [String]?
                let covers: [String]?
            }
            let id: String
            let name: String
            let accent: String?
            let variants: [Variant]
        }
        let logos: [Entry]
        let match: [String: String]
    }
}

/// 一个标志最终落在哪儿。
public struct FrameLogoPlacement: Sendable, Equatable {
    /// 资源路径，相对 Logos 目录。
    public var asset: String
    /// 未旋转时画进这个框，绕框心旋转。
    public var rect: CGRect
    /// 染色；nil = 保留标志原本的颜色。
    public var tint: LayoutColor?
    /// 不透明度 0–1。
    public var opacity: CGFloat
    /// 旋转角度（度）。竖条里的横向字标会转 90° 顺着条子读。
    public var rotation: CGFloat
    /// 落在哪条带上。避让逻辑只看下留白那条 —— 那才是标志和参数行挤在一起的地方。
    public var region: FrameAnchor.Region

    public init(
        asset: String,
        rect: CGRect,
        tint: LayoutColor?,
        opacity: CGFloat = 1,
        rotation: CGFloat = 0,
        region: FrameAnchor.Region = .bottom
    ) {
        self.asset = asset
        self.rect = rect
        self.tint = tint
        self.opacity = opacity
        self.rotation = rotation
        self.region = region
    }

    /// 转完之后的轴对齐外框。体检和画布边界判断看的是这个。
    public var visualRect: CGRect {
        guard rotation != 0 else { return rect }
        if abs(rotation.truncatingRemainder(dividingBy: 180)) == 90 {
            return CGRect(
                x: rect.midX - rect.height / 2,
                y: rect.midY - rect.width / 2,
                width: rect.height,
                height: rect.width)
        }
        // 任意角度：取四角的轴对齐外框。
        let angle = rotation * .pi / 180
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ].map { point -> CGPoint in
            let dx = point.x - rect.midX
            let dy = point.y - rect.midY
            return CGPoint(
                x: rect.midX + dx * cos(angle) - dy * sin(angle),
                y: rect.midY + dx * sin(angle) + dy * cos(angle))
        }
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        return CGRect(
            x: xs.min() ?? rect.minX, y: ys.min() ?? rect.minY,
            width: (xs.max() ?? rect.maxX) - (xs.min() ?? rect.minX),
            height: (ys.max() ?? rect.maxY) - (ys.min() ?? rect.minY))
    }
}
