import Foundation
import ImageIO

/// 读取照片 EXIF 的关键字段。
///
/// 分两条路：
///
/// - 普通照片（JPG / HEIC / HIF …）走 ImageIO；
/// - 相机 RAW（ARW / CR2 / NEF …）ImageIO 打不开（实测 `CGImageSourceCreateWithURL` 返回 nil），
///   所以自己解析它内部的 TIFF 结构。
public enum OrganizerEXIFReader {

    /// 解析出来的 EXIF 字段。
    public struct Info: Sendable, Equatable {
        /// 相机厂商（TIFF `Make`，0x010F）。
        public let make: String?
        /// 机型（TIFF `Model`，0x0110）。
        public let model: String?
        /// 拍摄时间（Exif `DateTimeOriginal`，0x9003）。
        public let dateTimeOriginal: Date?
        /// 数字化时间（Exif `DateTimeDigitized`，0x9004）。
        public let dateTimeDigitized: Date?
        /// 文件修改时间（TIFF `DateTime`，0x0132）。
        public let dateTime: Date?

        public init(
            make: String? = nil,
            model: String? = nil,
            dateTimeOriginal: Date? = nil,
            dateTimeDigitized: Date? = nil,
            dateTime: Date? = nil
        ) {
            self.make = make
            self.model = model
            self.dateTimeOriginal = dateTimeOriginal
            self.dateTimeDigitized = dateTimeDigitized
            self.dateTime = dateTime
        }

        /// 按 DateTimeOriginal → DateTimeDigitized → DateTime 的优先级取拍摄时间。
        public var resolvedDate: Date? {
            dateTimeOriginal ?? dateTimeDigitized ?? dateTime
        }
    }

    /// 用 ImageIO 读取照片 EXIF（普通照片 / HEIC / HIF 走这条路）。
    public static func readPhotoEXIF(url: URL) -> Info {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return Info()
        }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]

        return Info(
            make: cleaned(tiff[kCGImagePropertyTIFFMake]),
            model: cleaned(tiff[kCGImagePropertyTIFFModel]),
            dateTimeOriginal: OrganizerDateResolver.exifDate(from: exif[kCGImagePropertyExifDateTimeOriginal]),
            dateTimeDigitized: OrganizerDateResolver.exifDate(from: exif[kCGImagePropertyExifDateTimeDigitized]),
            dateTime: OrganizerDateResolver.exifDate(from: tiff[kCGImagePropertyTIFFDateTime])
        )
    }

    /// 解析内存中的 TIFF 字节流（相机 RAW 就是 TIFF 变体）。
    public static func parseTIFF(_ data: Data) -> Info {
        parseTIFF(source: OrganizerByteSource(data: data))
    }

    /// 解析磁盘上的 TIFF 文件（相机 RAW）。
    ///
    /// 只取需要的几个标签，**不解码传感器数据** —— 很快，也不依赖任何第三方库。
    public static func parseTIFF(fileURL: URL) -> Info {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return Info() }
        defer { try? handle.close() }
        return parseTIFF(source: OrganizerByteSource(handle: handle))
    }

    // MARK: - TIFF 解析

    /// TIFF 标签号。
    private enum Tag {
        static let make: UInt16 = 0x010F
        static let model: UInt16 = 0x0110
        static let dateTime: UInt16 = 0x0132
        static let exifIFD: UInt16 = 0x8769
        static let dateTimeOriginal: UInt16 = 0x9003
        static let dateTimeDigitized: UInt16 = 0x9004
    }

    /// 一个 IFD 条目的值：只保留用得上的两种（文本 / 整数）。
    private enum Value {
        case text(String)
        case number(UInt64)
    }

    /// IFD 条目数上限：坏文件不该把工具拖死。
    private static let maxEntries = 4096

    private static func parseTIFF(source: OrganizerByteSource) -> Info {
        guard let header = source.read(offset: 0, count: 8) else { return Info() }
        let bytes = [UInt8](header)
        let littleEndian: Bool
        switch (bytes[0], bytes[1]) {
        case (0x49, 0x49): littleEndian = true       // "II"
        case (0x4D, 0x4D): littleEndian = false      // "MM"
        default: return Info()
        }
        guard readUInt16(bytes, at: 2, littleEndian: littleEndian) == 42 else { return Info() }
        guard let ifd0Offset = readUInt32(bytes, at: 4, littleEndian: littleEndian) else { return Info() }

        guard let ifd0 = parseIFD(source, littleEndian: littleEndian, offset: Int(ifd0Offset)) else {
            return Info()
        }

        let make = text(in: ifd0[Tag.make])
        let model = text(in: ifd0[Tag.model])
        let dateTime = date(in: ifd0[Tag.dateTime])
        var original = date(in: ifd0[Tag.dateTimeOriginal])
        var digitized = date(in: ifd0[Tag.dateTimeDigitized])

        // Exif 子 IFD（0x8769 指向）里才有真正的拍摄时间。
        if let offset = number(in: ifd0[Tag.exifIFD]),
           let sub = parseIFD(source, littleEndian: littleEndian, offset: Int(offset)) {
            if let value = date(in: sub[Tag.dateTimeOriginal]) { original = value }
            if let value = date(in: sub[Tag.dateTimeDigitized]) { digitized = value }
        }

        // 少数相机把 DateTimeOriginal 直接放在 IFD0，上面已经兜住了。
        return Info(
            make: make,
            model: model,
            dateTimeOriginal: original,
            dateTimeDigitized: digitized,
            dateTime: dateTime
        )
    }

    /// 读一个 IFD，返回 {标签号: 值}。
    private static func parseIFD(
        _ source: OrganizerByteSource,
        littleEndian: Bool,
        offset: Int
    ) -> [UInt16: Value]? {
        guard offset > 0, let countData = source.read(offset: offset, count: 2) else { return nil }
        let countBytes = [UInt8](countData)
        guard let count = readUInt16(countBytes, at: 0, littleEndian: littleEndian) else { return nil }
        // 明显不对就放弃（坏文件不该把工具拖死）。
        guard count <= maxEntries else { return nil }
        guard let body = source.read(offset: offset + 2, count: Int(count) * 12) else { return nil }

        let bytes = [UInt8](body)
        var tags: [UInt16: Value] = [:]
        for index in 0..<Int(count) {
            let base = index * 12
            guard base + 12 <= bytes.count else { break }
            guard let tag = readUInt16(bytes, at: base, littleEndian: littleEndian),
                  let type = readUInt16(bytes, at: base + 2, littleEndian: littleEndian),
                  let valueCount = readUInt32(bytes, at: base + 4, littleEndian: littleEndian) else { continue }
            guard let unitSize = typeSize(type) else { continue }
            let total = Int(unitSize) * Int(valueCount)
            guard total > 0 else { continue }

            var raw: Data?
            if total <= 4 {
                raw = Data(bytes[base + 8..<(base + 8 + total)])
            } else {
                guard let valueOffset = readUInt32(bytes, at: base + 8, littleEndian: littleEndian) else { continue }
                raw = source.read(offset: Int(valueOffset), count: total)
            }
            guard let raw, let value = decode(type: type, raw: raw, littleEndian: littleEndian) else { continue }
            tags[tag] = value
        }
        return tags
    }

    /// TIFF 各种类型的字节数。
    private static func typeSize(_ type: UInt16) -> UInt32? {
        switch type {
        case 1, 2, 6, 7: return 1      // BYTE / ASCII / SBYTE / UNDEFINED
        case 3, 8: return 2           // SHORT / SSHORT
        case 4, 9, 11: return 4        // LONG / SLONG / FLOAT
        case 5, 10, 12: return 8       // RATIONAL / SRATIONAL / DOUBLE
        case 13: return 4              // IFD（少数文件拿它当指针用）
        default: return nil
        }
    }

    /// 把原始字节解成值。
    private static func decode(type: UInt16, raw: Data, littleEndian: Bool) -> Value? {
        let bytes = [UInt8](raw)
        switch type {
        case 2:                                     // ASCII
            let end = bytes.firstIndex(of: 0) ?? bytes.count
            let text = String(decoding: bytes[0..<end], as: UTF8.self)
            return .text(text)
        case 3:                                     // SHORT
            guard let value = readUInt16(bytes, at: 0, littleEndian: littleEndian) else { return nil }
            return .number(UInt64(value))
        case 4, 13:                                 // LONG / IFD
            guard let value = readUInt32(bytes, at: 0, littleEndian: littleEndian) else { return nil }
            return .number(UInt64(value))
        default:
            return nil
        }
    }

    private static func text(in value: Value?) -> String? {
        guard let value, case .text(let raw) = value else { return nil }
        return cleaned(raw)
    }

    private static func number(in value: Value?) -> UInt64? {
        guard let value, case .number(let raw) = value else { return nil }
        return raw
    }

    private static func date(in value: Value?) -> Date? {
        guard let value, case .text(let raw) = value else { return nil }
        return OrganizerDateResolver.exifDate(from: raw)
    }

    /// 去掉首尾空白与 NUL（EXIF 里的定长字符串常带 NUL 尾巴）。
    static func cleaned(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int, littleEndian: Bool) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        let low = UInt16(bytes[offset])
        let high = UInt16(bytes[offset + 1])
        return littleEndian ? (low | (high << 8)) : ((low << 8) | high)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int, littleEndian: Bool) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        if littleEndian {
            for index in (0..<4).reversed() {
                value = (value << 8) | UInt32(bytes[offset + index])
            }
        } else {
            for index in 0..<4 {
                value = (value << 8) | UInt32(bytes[offset + index])
            }
        }
        return value
    }
}

/// 随机读取的字节源：文件走 FileHandle（省内存），内存数据直接切片。
///
/// TIFF 里的偏移是跳跃的，所以需要随机读；一次把几十 MB 的 RAW 读进内存没必要。
struct OrganizerByteSource {
    private let data: Data?
    private let handle: FileHandle?

    init(data: Data) {
        self.data = data
        self.handle = nil
    }

    init(handle: FileHandle) {
        self.data = nil
        self.handle = handle
    }

    /// 读 `count` 个字节；越界返回 nil。
    func read(offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        if let data {
            guard offset <= data.count, count <= data.count - offset else { return nil }
            let start = data.startIndex + offset
            return data.subdata(in: start..<(start + count))
        }
        if let handle {
            do {
                try handle.seek(toOffset: UInt64(offset))
                return try handle.read(upToCount: count)
            } catch {
                return nil
            }
        }
        return nil
    }
}
