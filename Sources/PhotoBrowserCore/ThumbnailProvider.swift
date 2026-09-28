import Foundation
import QuickLookThumbnailing
import ImageIO
import CoreGraphics

/// 缩略图缓存与加载。
///
/// v1 不建立自建的持久化缩略图缓存（不写入用户照片目录），
/// 只使用系统能力（QuickLook，失败时回退 ImageIO）并做内存缓存。
public final class ThumbnailProvider: @unchecked Sendable {
    public static let shared = ThumbnailProvider()

    /// 支持的缓存档位（长边像素）。
    public static let buckets: [Int] = [256, 512, 1024, 2048]

    private let cache = NSCache<NSString, CGImageBox>()
    private let lock = NSLock()
    private var inflight: [String: Task<CGImage?, Never>] = [:]

    public init(memoryLimit: Int = 500) {
        cache.countLimit = memoryLimit
        // 光限张数不够：2048 档一张就是 16 MB，500 张封顶 8 GB。
        // 按字节卡住，超了先丢最旧的（缩略图丢了重新生成，代价很小）。
        cache.totalCostLimit = 512 * 1024 * 1024
    }

    /// 选择最接近需求的缓存档位。
    public static func bucket(forPixelSize pixel: CGFloat) -> Int {
        let target = Int(max(64, pixel.rounded(.up)))
        for bucket in buckets where bucket >= target { return bucket }
        return buckets.last ?? 1024
    }

    public static func cacheKey(url: URL, bucket: Int) -> String {
        "\(url.path)|\(bucket)"
    }

    /// 取缩略图（带内存缓存 + 并发去重 + 取消支持）。
    public func thumbnail(for url: URL, maxPixelSize: CGFloat) async -> CGImage? {
        let bucket = Self.bucket(forPixelSize: maxPixelSize)
        let key = Self.cacheKey(url: url, bucket: bucket)

        if let cached = cache.object(forKey: key as NSString) {
            return cached.image
        }

        // 并发去重：同一个文件 + 同一档位只做一次加载。
        let existing: Task<CGImage?, Never>? = lock.withLock { inflight[key] }
        let task: Task<CGImage?, Never>
        if let existing {
            task = existing
        } else {
            task = Task.detached(priority: .utility) { () -> CGImage? in
                await Self.load(url: url, bucket: bucket)
            }
            lock.withLock { inflight[key] = task }
        }

        let image = await task.value

        if existing == nil {
            lock.withLock { inflight[key] = nil }
        }

        if let image {
            cache.setObject(
                CGImageBox(image),
                forKey: key as NSString,
                cost: ImageLoader.byteCost(of: image))
        }
        return image
    }

    public func cachedThumbnail(for url: URL, maxPixelSize: CGFloat) -> CGImage? {
        let bucket = Self.bucket(forPixelSize: maxPixelSize)
        return cache.object(forKey: Self.cacheKey(url: url, bucket: bucket) as NSString)?.image
    }

    public func clearCache() {
        cache.removeAllObjects()
    }

    /// 丢弃某个文件的所有缓存档位。
    /// 文件被删除后调用，避免同一路径以后被别的照片复用时读到旧图。
    public func evict(url: URL) {
        let prefix = url.path + "|"
        for bucket in Self.buckets {
            cache.removeObject(forKey: Self.cacheKey(url: url, bucket: bucket) as NSString)
        }

        let cancelled = lock.withLock { () -> [Task<CGImage?, Never>] in
            let keys = inflight.keys.filter { $0.hasPrefix(prefix) }
            var tasks: [Task<CGImage?, Never>] = []
            for key in keys {
                if let task = inflight.removeValue(forKey: key) { tasks.append(task) }
            }
            return tasks
        }
        for task in cancelled { task.cancel() }
    }

    // MARK: - 实际加载

    static func load(url: URL, bucket: Int) async -> CGImage? {
        if Task.isCancelled { return nil }
        if let image = await quickLookThumbnail(url: url, pixelSize: bucket) {
            return image
        }
        if Task.isCancelled { return nil }
        return imageIOThumbnail(url: url, pixelSize: bucket)
    }

    /// 使用系统 QuickLook（原生支持 HEIC / RAW / 视频首帧）。
    static func quickLookThumbnail(url: URL, pixelSize: Int) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pixelSize, height: pixelSize),
            scale: 1,
            representationTypes: [.thumbnail, .lowQualityThumbnail])

        do {
            let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            return representation.cgImage
        } catch {
            return nil
        }
    }

    /// 回退方案：ImageIO 直接降采样，覆盖 QuickLook 未能处理的 RAW / HEIC。
    static func imageIOThumbnail(url: URL, pixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize
        ]
        // 内嵌缩略图优先（速度快），但如果它比请求尺寸小太多（iPhone JPEG 里只有 120×160），
        // 就回退到整图降采样，避免照片墙糊成一片。
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
           max(image.width, image.height) >= Int(Double(pixelSize) * 0.55) {
            return image
        }
        let forcedOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, forcedOptions as CFDictionary)
    }
}

/// CGImage 的 Sendable 包装（CGImage 本身不可变，跨线程只读使用）。
final class CGImageBox: @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
