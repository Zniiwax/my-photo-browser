import Foundation
import ImageIO
import CoreGraphics

/// 查看器使用的高质量图像加载（按需降采样，避免一次解码上百 MB）。
public enum ImageLoader {
    /// 长边上限：足够 100% 查看细节，同时控制内存占用。
    public static let defaultMaxPixelSize = 6144

    /// 最近查看过的几张原图，让上一张/下一张切换是瞬时的。
    ///
    /// 两个上限都要有：只限张数是不够的 —— 一张 6144px 的原图解码后约 100 MB，
    /// 12 张就是 1.2 GB。按字节卡住之后，碰上大图会先丢旧的，而不是一路涨上去。
    private static let cache: NSCache<NSString, CGImageBox> = {
        let cache = NSCache<NSString, CGImageBox>()
        cache.countLimit = 12
        cache.totalCostLimit = 256 * 1024 * 1024
        return cache
    }()

    /// 一张解码后的图占多少字节（RGBA，每像素 4 字节）。
    static func byteCost(of image: CGImage) -> Int {
        image.bytesPerRow * image.height
    }

    public static func cachedImage(url: URL) -> CGImage? {
        cache.object(forKey: url.path as NSString)?.image
    }

    public static func loadImage(url: URL, maxPixelSize: Int = defaultMaxPixelSize) async -> CGImage? {
        if let cached = cachedImage(url: url) { return cached }
        let image = await Task.detached(priority: .userInitiated) {
            loadImageSync(url: url, maxPixelSize: maxPixelSize)
        }.value
        if let image {
            cache.setObject(
                CGImageBox(image),
                forKey: url.path as NSString,
                cost: byteCost(of: image))
        }
        return image
    }

    public static func loadImageSync(url: URL, maxPixelSize: Int = defaultMaxPixelSize) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        // 注意：这里必须用 FromImageAlways。
        // iPhone 等相机拍的 JPEG 会在文件里内嵌一张很小的预览图（实测 120×160），
        // 用 FromImageIfAbsent 会直接把那张小图当成"照片"返回，
        // 于是查看器里再怎么"适应窗口"也只有 120×160 那么小。
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return image
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 丢弃某个文件的缓存原图（删除后调用，避免路径复用读到旧图）。
    public static func evict(url: URL) {
        cache.removeObject(forKey: url.path as NSString)
    }
}
