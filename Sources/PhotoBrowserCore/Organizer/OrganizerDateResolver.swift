import Foundation

/// 解析出的拍摄 / 录制时间。
public struct OrganizerDateInfo: Sendable {
    /// 时间本身。
    public let date: Date
    /// 时间从哪儿来的（EXIF / 视频元数据 / 文件名 / 文件时间）。
    public let source: OrganizerDateSource
    /// 可读的日期时间字符串（如 `2023-09-15 10:11:12`）。
    public let detail: String?
    /// EXIF 里的相机厂商（Apple / SONY / Canon…），用来判断是不是 iPhone 拍的。
    public let cameraMake: String?

    public init(date: Date, source: OrganizerDateSource, detail: String? = nil, cameraMake: String? = nil) {
        self.date = date
        self.source = source
        self.detail = detail
        self.cameraMake = cameraMake
    }
}

/// 拍摄 / 录制日期解析。
///
/// 优先级（拿到合理日期即停止）：
///
/// 1. 照片 EXIF：`DateTimeOriginal` → `DateTimeDigitized` → `DateTime`
/// 2. 视频容器：MOV/MP4 的 `mvhd` 创建时间（UTC 转本机时区）→ `moov` 里的 ISO 时间串
/// 3. 文件名：`IMG_20230101_123456` / `PXL_20230101_123456789` / `2023-01-01` / `2023.01.01`
/// 4. 文件时间：mtime 与创建时间取较早者
public enum OrganizerDateResolver {

    /// 合理年份范围：超出就当这个日期不可信。
    public static let minimumPlausibleYear = 1990
    /// 合理年份范围：超出就当这个日期不可信。
    public static let maximumPlausibleYear = 2099

    /// 格里历 + 本机时区。
    ///
    /// 固定用格里历是为了不受系统日历设置影响（有的地区默认是佛历）；
    /// 时区用本机，因为 EXIF 里的时间没有时区信息，按拍摄地理解才对得上「当天」。
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// 解析一个文件的时间。
    public static func resolve(url: URL, kind: OrganizerKind) -> OrganizerDateInfo {
        switch kind {
        case .photo:
            let exif = photoEXIF(url: url)
            if let date = exif.date {
                return OrganizerDateInfo(date: date, source: .exif, detail: detailText(date), cameraMake: exif.make)
            }
            if let date = filenameDate(of: url.lastPathComponent) {
                return OrganizerDateInfo(date: date, source: .filename, detail: detailText(date), cameraMake: exif.make)
            }
            let date = fileDate(url)
            return OrganizerDateInfo(date: date, source: .fileTime, detail: detailText(date), cameraMake: exif.make)

        case .video:
            if let date = videoDate(url) {
                return OrganizerDateInfo(date: date, source: .video, detail: detailText(date))
            }
            if let date = filenameDate(of: url.lastPathComponent) {
                return OrganizerDateInfo(date: date, source: .filename, detail: detailText(date))
            }
            let date = fileDate(url)
            return OrganizerDateInfo(date: date, source: .fileTime, detail: detailText(date))

        case .sidecar, .other:
            if let date = filenameDate(of: url.lastPathComponent) {
                return OrganizerDateInfo(date: date, source: .filename, detail: detailText(date))
            }
            let date = fileDate(url)
            return OrganizerDateInfo(date: date, source: .fileTime, detail: detailText(date))
        }
    }

    // MARK: - 照片 EXIF

    /// 读一张照片的 EXIF：返回 (拍摄时间, 相机厂商)。
    ///
    /// 相机 RAW（ARW / CR2 / NEF…）ImageIO 打不开，所以自己解析它内部的 TIFF；
    /// 其它格式走 ImageIO。两者都可能读不到（文件损坏、压根没有 EXIF），
    /// 这时退回文件名和文件时间。
    static func photoEXIF(url: URL) -> (date: Date?, make: String?) {
        let suffix = OrganizerMediaTypes.normalizedExtension(of: url)
        if OrganizerMediaTypes.rawExtensions.contains(suffix) {
            let raw = OrganizerEXIFReader.parseTIFF(fileURL: url)
            if let date = raw.resolvedDate {
                return (date, raw.make)
            }
            let fallback = OrganizerEXIFReader.readPhotoEXIF(url: url)
            return (fallback.resolvedDate, fallback.make ?? raw.make)
        }
        let info = OrganizerEXIFReader.readPhotoEXIF(url: url)
        return (info.resolvedDate, info.make)
    }

    /// 解析 EXIF 的时间字符串（`yyyy:MM:dd HH:mm:ss`）。
    ///
    /// 以 `0000` 开头的当无效（有些设备会写全零）。
    static func exifDate(from raw: Any?) -> Date? {
        guard let text = raw as? String else { return nil }
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
        guard !value.isEmpty, !value.hasPrefix("0000") else { return nil }

        let parts = value.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2 else { return nil }

        let dateParts = parts[0].contains(":")
            ? parts[0].split(separator: ":", omittingEmptySubsequences: false)
            : parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard dateParts.count == 3 else { return nil }

        let timeParts = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard timeParts.count == 2 || timeParts.count == 3 else { return nil }

        guard let year = Int(dateParts[0]), let month = Int(dateParts[1]), let day = Int(dateParts[2]),
              let hour = Int(timeParts[0]), let minute = Int(timeParts[1]) else { return nil }
        let second = timeParts.count == 3 ? Int(timeParts[2]) ?? 0 : 0

        return makeDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    }

    // MARK: - 文件名 / 文件时间

    /// 文件名里的日期（`IMG_20230915_101112` / `2023-09-15` / `2023.09.15`）。
    static func filenameDate(of name: String) -> Date? {
        guard let datePattern = Self.filenameDatePattern else { return nil }
        let range = NSRange(name.startIndex..., in: name)
        for match in datePattern.matches(in: name, options: [], range: range) {
            guard let fullRange = Range(match.range, in: name),
                  let yearRange = Range(match.range(at: 1), in: name),
                  let monthRange = Range(match.range(at: 2), in: name),
                  let dayRange = Range(match.range(at: 3), in: name),
                  let year = Int(name[yearRange]), let month = Int(name[monthRange]), let day = Int(name[dayRange]) else {
                continue
            }
            // 时间只可能出现在日期后面，所以只看日期之后的那截。
            let tail = String(name[fullRange.upperBound...])
            let (hour, minute, second) = filenameTime(tail)
            if let candidate = makeDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second),
               isPlausible(candidate) {
                return candidate
            }
        }
        return nil
    }

    /// 文件名日期后面跟着的时间（`101112` / `10:11:12` / `10-11-12`）。
    static func filenameTime(_ tail: String) -> (Int, Int, Int) {
        guard let timePattern = Self.filenameTimePattern else { return (0, 0, 0) }
        let prefix = String(tail.prefix(20))
        let range = NSRange(prefix.startIndex..., in: prefix)
        guard let match = timePattern.firstMatch(in: prefix, options: [], range: range),
              match.range.location == 0,   // Python 版用的是 re.match：必须从头开始
              let hourRange = Range(match.range(at: 1), in: prefix),
              let minuteRange = Range(match.range(at: 2), in: prefix),
              let secondRange = Range(match.range(at: 3), in: prefix),
              let hour = Int(prefix[hourRange]), let minute = Int(prefix[minuteRange]), let second = Int(prefix[secondRange]) else {
            return (0, 0, 0)
        }
        if hour > 23 || minute > 59 || second > 59 { return (0, 0, 0) }
        return (hour, minute, second)
    }

    /// 文件时间：mtime 与创建时间取较早者。
    static func fileDate(_ url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        let modified = values?.contentModificationDate
        let created = values?.creationDate
        switch (modified, created) {
        case let (modified?, created?): return min(modified, created)
        case let (modified?, nil): return modified
        case let (nil, created?): return created
        default: return Date()
        }
    }

    // MARK: - 视频容器

    /// 视频的录制时间：先看 `mvhd` 创建时间，再兜底扫 `moov` 里的 ISO 时间串。
    static func videoDate(_ url: URL) -> Date? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize > 0 else { return nil }
        let size = Int(fileSize)
        if let date = mvhdCreationTime(handle: handle, fileSize: size) { return date }
        return moovISODate(handle: handle, fileSize: size)
    }

    /// `moov/mvhd` 里的创建时间（1904 起的秒数，UTC）。
    private static func mvhdCreationTime(handle: FileHandle, fileSize: Int) -> Date? {
        guard let moov = findBox(handle: handle, start: 0, end: fileSize, wanted: Array("moov".utf8)),
              let mvhd = findBox(handle: handle, start: moov.0, end: moov.1, wanted: Array("mvhd".utf8)) else {
            return nil
        }
        guard let head = readAt(handle, offset: mvhd.0, count: 4) else { return nil }
        let bytes = [UInt8](head)
        let version = bytes[0]
        let width = version == 1 ? 8 : 4
        guard let raw = readAt(handle, offset: mvhd.0 + 4, count: width) else { return nil }
        let rawBytes = [UInt8](raw)

        var seconds: UInt64 = 0
        for byte in rawBytes { seconds = (seconds << 8) | UInt64(byte) }
        if seconds == 0 || seconds == 0xFFFF_FFFF || seconds == 0xFFFF_FFFF_FFFF_FFFF { return nil }

        // mvhd 存的是 UTC；按本机时区理解，跨零点时「拍摄当天」才对得上。
        // 1904 纪元比 1970 纪元晚 2082844800 秒。
        let date = Date(timeIntervalSince1970: 2_082_844_800 + TimeInterval(seconds))
        return isPlausible(date) ? date : nil
    }

    /// 兜底：部分相机把拍摄时间写在 `moov` 的 `©day` 等字段里。
    private static func moovISODate(handle: FileHandle, fileSize: Int) -> Date? {
        guard let moov = findBox(handle: handle, start: 0, end: fileSize, wanted: Array("moov".utf8)) else {
            return nil
        }
        let length = min(moov.1 - moov.0, 8 * 1024 * 1024)
        guard length > 0, let blob = readAt(handle, offset: moov.0, count: length) else { return nil }
        guard let pattern = Self.isoDatePattern else { return nil }
        let text = String(decoding: blob, as: UTF8.self)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, options: [], range: range),
              let matchRange = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[matchRange])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let date = formatter.date(from: value), isPlausible(date) else { return nil }
        return date
    }

    /// 遍历 ISO BMFF（MP4/MOV）盒子，找到第一个类型匹配的。
    private static func findBox(handle: FileHandle, start: Int, end: Int, wanted: [UInt8]) -> (Int, Int)? {
        var position = start
        while position + 8 <= end {
            guard let header = readAt(handle, offset: position, count: 8) else { return nil }
            let bytes = [UInt8](header)
            var size: UInt64 = 0
            for byte in bytes[0..<4] { size = (size << 8) | UInt64(byte) }
            let type = Array(bytes[4..<8])
            var headerSize = 8
            if size == 1 {
                guard let extended = readAt(handle, offset: position + 8, count: 8) else { return nil }
                let extendedBytes = [UInt8](extended)
                size = 0
                for byte in extendedBytes { size = (size << 8) | UInt64(byte) }
                headerSize = 16
            } else if size == 0 {
                size = UInt64(end - position)
            }
            if size < UInt64(headerSize) || position + Int(size) > end {
                // 截断文件：把剩余区域当最后一个盒子，避免死循环。
                size = UInt64(end - position)
                if size < UInt64(headerSize) { return nil }
            }
            if type == wanted {
                return (position + headerSize, position + Int(size))
            }
            position += Int(size)
        }
        return nil
    }

    private static func readAt(_ handle: FileHandle, offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    // MARK: - 工具

    /// 组装本机时区下的日期。
    static func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }

    /// 年份是否在合理范围内。
    static func isPlausible(_ date: Date) -> Bool {
        let year = calendar.component(.year, from: date)
        return year >= minimumPlausibleYear && year <= maximumPlausibleYear
    }

    /// 可读的日期时间字符串（Python 版是 `isoformat(sep=" ")` 的形状）。
    static func detailText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    /// 文件名里的日期：`(19|20)\d{2}[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])`。
    private static let filenameDatePattern = try? NSRegularExpression(
        pattern: #"(?<!\d)((?:19|20)\d{2})[-_.]?(0[1-9]|1[0-2])[-_.]?(0[1-9]|[12]\d|3[01])(?!\d)"#
    )

    /// 文件名里紧跟日期的时间。
    private static let filenameTimePattern = try? NSRegularExpression(
        pattern: #"[-_.]?(\d{2})[-_.:]?(\d{2})[-_.:]?(\d{2})(?!\d)"#
    )

    /// `moov` 里的 ISO 时间串。
    private static let isoDatePattern = try? NSRegularExpression(
        pattern: #"((?:19|20)\d{2}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})"#
    )
}
