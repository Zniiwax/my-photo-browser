import Foundation

/// 相框要用的拍摄信息。从 `MediaDetails` 摘出来的一小撮，
/// 让相框引擎不必依赖那个更重的类型。
public struct FrameInfo: Sendable, Equatable {
    public var cameraMake: String?
    public var cameraModel: String?
    public var lensModel: String?
    public var focalLength: Double?
    public var focalLength35: Double?
    public var aperture: Double?
    public var exposureTime: Double?
    public var iso: Int?
    public var captureDate: Date?

    public init(
        cameraMake: String? = nil,
        cameraModel: String? = nil,
        lensModel: String? = nil,
        focalLength: Double? = nil,
        focalLength35: Double? = nil,
        aperture: Double? = nil,
        exposureTime: Double? = nil,
        iso: Int? = nil,
        captureDate: Date? = nil
    ) {
        self.cameraMake = cameraMake
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.focalLength = focalLength
        self.focalLength35 = focalLength35
        self.aperture = aperture
        self.exposureTime = exposureTime
        self.iso = iso
        self.captureDate = captureDate
    }

    /// 有没有任何可用的拍摄信息。全空时相框只出「照片 + 留白」。
    public var isEmpty: Bool {
        cameraText == nil && lensText == nil && focalText == nil
            && apertureText == nil && shutterText == nil && isoText == nil
    }

    // MARK: - 相框上的写法

    /// 相机：`NIKON Z 8`、`SONY ILCE-7M4`、`Canon EOS R5`。
    ///
    /// 两个坑都在真实 EXIF 里：厂商字段带着公司后缀（`NIKON CORPORATION`），
    /// 而机型号本身又把品牌写了一遍（`NIKON Z 8`、`Canon EOS R5`）。
    /// 照字面拼就是「尼康 尼康 Z8」——所以先去后缀，机型号已经带品牌就只用机型号。
    public var cameraText: String? {
        let trimmed = cameraModel?.trimmingCharacters(in: .whitespaces)
        let model = (trimmed?.isEmpty == false) ? trimmed : nil
        guard let make = makeName else { return model }
        guard let model else { return make }
        if model.lowercased().hasPrefix(make.lowercased()) { return model }
        return "\(make) \(model)"
    }

    /// 品牌名，用于「品牌字标」那一行（大写 + 加字距由模板控制）。
    /// 厂商字段常写成 `NIKON CORPORATION`、`Canon` 这类，这里只做规整。
    public var brandText: String? { makeName }

    /// 规整过的厂商名：去掉公司后缀。
    ///
    /// EXIF 里同一个品牌写法很杂（`NIKON CORPORATION`、`RICOH IMAGING COMPANY, LTD.`、
    /// `LEICA CAMERA AG`），后缀还要能连着剥几层，所以是循环而不是一次替换。
    var makeName: String? {
        guard var name = cameraMake?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            return nil
        }
        let suffixes = [
            " CORPORATION", " CORPORATE", " COMPANY, LTD.", " COMPANY, LTD",
            " COMPANY", " IMAGING", " CAMERA AG", " CO.,LTD", " CO., LTD", " INC.", " INC", " AG"
        ]
        var stripped = true
        while stripped {
            stripped = false
            for suffix in suffixes where name.uppercased().hasSuffix(suffix) {
                name.removeLast(suffix.count)
                name = name.trimmingCharacters(in: .whitespaces)
                stripped = true
            }
        }
        return name.isEmpty ? nil : name
    }

    public var lensText: String? {
        guard let lens = lensModel?.trimmingCharacters(in: .whitespaces), !lens.isEmpty else {
            return nil
        }
        return lens
    }

    /// `24mm`；有 35mm 等效且相差较大时用 `24mm (36mm)`。
    public var focalText: String? {
        guard let focalLength, focalLength > 0 else { return nil }
        let base = String(format: "%.0fmm", focalLength)
        guard let focalLength35, focalLength35 > 0,
              abs(focalLength35 - focalLength) > 1 else { return base }
        return "\(base) (\(Int(focalLength35.rounded()))mm)"
    }

    public var apertureText: String? {
        guard let aperture, aperture > 0 else { return nil }
        return aperture < 10
            ? String(format: "f/%.1f", aperture)
            : String(format: "f/%.0f", aperture)
    }

    /// `1/500`（不带单位，跟机身上的写法一致）。
    public var shutterText: String? {
        guard let exposureTime, exposureTime > 0 else { return nil }
        if exposureTime >= 1 {
            return exposureTime.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0fs", exposureTime)
                : String(format: "%.1fs", exposureTime)
        }
        return "1/\(Int((1 / exposureTime).rounded()))"
    }

    public var isoText: String? {
        guard let iso, iso > 0 else { return nil }
        return "ISO \(iso)"
    }

    /// 只有数字的 ISO，给「ISO | 125」这种带标签的写法用。
    public var isoNumberText: String? {
        guard let iso, iso > 0 else { return nil }
        return String(iso)
    }

    public var dateText: String? {
        guard let captureDate else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: captureDate)
    }
}

extension FrameInfo {
    /// 从查看器用的完整信息里摘出相框要的那几项。
    public init(_ details: MediaDetails) {
        self.init(
            cameraMake: details.cameraMake,
            cameraModel: details.cameraModel,
            lensModel: details.lensModel,
            focalLength: details.focalLength,
            focalLength35: details.focalLength35,
            aperture: details.aperture,
            exposureTime: details.exposureTime,
            iso: details.iso,
            captureDate: details.captureDate)
    }
}

/// 相框里可用的曝光字段。
public enum FrameExifField: String, Sendable, CaseIterable, Identifiable {
    case focal
    case aperture
    case shutter
    case iso

    public var id: String { rawValue }

    /// 带标签写法里的词。
    public var label: String {
        switch self {
        case .focal: return "Focal"
        case .aperture: return "Aperture"
        case .shutter: return "Shutter"
        case .iso: return "ISO"
        }
    }

    /// 纯值形式。
    public func value(_ info: FrameInfo) -> String? {
        switch self {
        case .focal: return info.focalText
        case .aperture: return info.apertureText
        case .shutter: return info.shutterText
        case .iso: return info.isoNumberText
        }
    }
}

/// 把模板里的 `{token}` 换成实际值。
public enum FrameToken: String, Sendable, CaseIterable {
    case cameraModel = "{camera_model}"
    case cameraBrand = "{camera_brand}"
    case lensModel = "{lens_model}"
    case focal = "{focal}"
    case aperture = "{aperture}"
    case shutter = "{shutter}"
    case iso = "{iso}"
    case date = "{date}"

    public func value(_ info: FrameInfo) -> String? {
        switch self {
        case .cameraModel: return info.cameraText
        case .cameraBrand: return info.brandText
        case .lensModel: return info.lensText
        case .focal: return info.focalText
        case .aperture: return info.apertureText
        case .shutter: return info.shutterText
        case .iso: return info.isoText
        case .date: return info.dateText
        }
    }

    /// 解析一段含占位符的文本。**任何一个占位符取不到值就返回 nil** ——
    /// 相框里宁可整行不出现，也不要出现 `{lens_model}` 这种字面量或者半行残缺。
    /// - Parameter suppressed: 已经在别处表达过的占位符（例如联名标志里已经有机型名），
    ///   含有它们的整行会被丢掉，免得同一件事写两遍。
    public static func resolve(
        _ content: String,
        info: FrameInfo,
        suppressed: Set<String> = []
    ) -> String? {
        for token in FrameToken.allCases
        where suppressed.contains(token.rawValue) && content.contains(token.rawValue) {
            return nil
        }
        var result = content
        var missing = false
        for token in FrameToken.allCases where result.contains(token.rawValue) {
            guard let value = token.value(info) else {
                missing = true
                continue
            }
            result = result.replacingOccurrences(of: token.rawValue, with: value)
        }
        guard !missing else { return nil }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 把曝光字段拼成一行。
    ///
    /// - `labeled: true` → `Aperture | f/8    ISO | 125`（词 + 值，用宽间隔分开）
    /// - 否则 → `f/8   |   1/500   |   ISO 125`
    public static func resolveExif(
        _ fields: [FrameExifField],
        info: FrameInfo,
        labeled: Bool
    ) -> String? {
        let parts = fields.compactMap { field -> String? in
            guard let value = field.value(info) else { return nil }
            return labeled ? "\(field.label) | \(value)" : value
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: labeled ? "      " : "   |   ")
    }
}
