import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 成品导出。
public enum LayoutExporter {

    /// 编码成 8bit PNG。
    public static func pngData(_ image: CGImage) -> Data? {
        let opaque = flattened(image) ?? image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, opaque, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// 成品全是实色，导出前把 alpha 通道去掉：
    /// 文件更小，也不会被一些平台当成「透明图」走另一条处理路径。
    static func flattened(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    @discardableResult
    public static func writePNG(_ image: CGImage, to url: URL) throws -> URL {
        guard let data = pngData(image) else { throw LayoutExportError.encodingFailed }
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 写进目录，返回实际写入的位置。
    ///
    /// - Parameters:
    ///   - name: 排版名（中文），只用于文件名。
    ///   - index: 批量出图时的序号，从 1 开始；单张传 nil 不加序号。
    ///   - sourceName: 成品的源图文件名（1:1 排版批量时用，替代序号）。
    @discardableResult
    public static func write(
        _ image: CGImage,
        into directory: URL,
        name: String,
        sourceName: String? = nil,
        index: Int? = nil,
        date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = ExportNaming.fileName(name: name, date: date, sourceName: sourceName, index: index)
        let target = ExportNaming.uniqueURL(in: directory, fileName: base, fileManager: fileManager)
        return try writePNG(image, to: target)
    }
}

public enum LayoutExportError: Error, LocalizedError {
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "PNG 编码失败"
        }
    }
}

/// 导出文件的命名与去重。单独拆出来是为了能单测。
public enum ExportNaming {

    /// 文件名格式：`2026-09-27 143022 散落拼贴.png`（批量时带 `-1`…）。
    ///
    /// `sourceName` 是这批成品各自的源图文件名。1:1 排版（一张进一张出）批量导出时
    /// **优先用它**替代 `-1`、`-2` 那种序号 —— 「时间 + 排版名 + -3」根本看不出这第 3 张
    /// 是哪张照片出的；带上源图名一眼就能对上。同名时 `uniqueURL` 仍会兜底加 `-2`。
    public static func fileName(
        name: String,
        date: Date,
        sourceName: String? = nil,
        index: Int? = nil,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let stamp = formatter.string(from: date)
        let source = sourceName.map { " " + sanitize(stem(of: $0)) } ?? ""
        let suffix = index.map { "-\($0)" } ?? ""
        return "\(stamp) \(sanitize(name))\(source)\(suffix).png"
    }

    /// 去掉扩展名 —— 文件名已经在前面带了格式信息，`IMG_1234.JPG` 里的 `.JPG` 只是噪音。
    static func stem(of fileName: String) -> String {
        let trimmed = (fileName as NSString).deletingPathExtension
        return trimmed.isEmpty ? fileName : trimmed
    }

    /// 同名时依次试 `-2`、`-3`…，不覆盖已有的成品。
    public static func uniqueURL(
        in directory: URL,
        fileName: String,
        fileManager: FileManager = .default
    ) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = directory.appendingPathComponent(fileName)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            candidate = directory.appendingPathComponent(next)
            counter += 1
            if counter > 9999 { break }
        }
        return candidate
    }

    /// 去掉文件名里不能用的字符（`/` 和 `:` 在 macOS 上会出问题）。
    static func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "排版" : trimmed
    }
}

/// 导出目录的默认值：`~/Downloads/PhotoBrowser 导出`，取不到就退回临时目录。
public enum ExportDirectory {
    public static var suggested: URL {
        let manager = FileManager.default
        if let downloads = manager.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            return downloads.appendingPathComponent(Self.folderName, isDirectory: true)
        }
        return manager.temporaryDirectory.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    /// 导出目录在「下载」里的文件夹名。
    public static let folderName = "PhotoBrowser 导出"
}

/// 「在访达中显示」应该指向哪儿。
///
/// 有个坑：把**不存在的路径**交给 `activateFileViewerSelecting`，Finder 不报错，
/// 而是静默打开某个上级目录（实测会跳到「图片」），看起来就像点错了地方。
/// 所以这里先把各种情况判清楚，再由调用方决定怎么呈现。
public enum ExportReveal {

    public enum Target: Equatable {
        /// 在访达里选中这个文件。
        case selectFile(URL)
        /// 打开这个目录。
        case openDirectory(URL)
        /// 路径已经不存在了，附上原路径供提示用。
        case missing(String)
    }

    public static func target(
        files: [URL],
        directory: URL,
        fileManager: FileManager = .default
    ) -> Target {
        // 只有一个成品时才值得在访达里选中它；批量导出打开目录更合理
        //（选中最后一个文件没有意义）。
        if files.count == 1, let file = files.first,
           fileManager.fileExists(atPath: file.path) {
            return .selectFile(file)
        }
        if fileManager.fileExists(atPath: directory.path) {
            return .openDirectory(directory)
        }
        return .missing(directory.path)
    }
}
