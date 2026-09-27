import Foundation
import CoreGraphics

/// 从照片里取一个可用作色块 / 底色 / 色带的代表色。
///
/// 对齐 skill 版 `sample_block_color()`：缩到 240px 以内 → 隔点抽样 → 丢掉死黑与死白
/// → 每个通道量化成 8 档 → 取出现最多的 3 个色簇求均值。
/// 这样取到的是照片的主色调，而不是被大片黑边或高光带偏的整体均值。
public enum BlockColorSampler {

    /// 用户没指定颜色时，色块 / 底色 / 色带都用它。
    ///
    /// - Parameters:
    ///   - region: 取色区域（0–1 相对坐标）。nil = 整张。
    ///   - saturate: 取色后的饱和度倍数。
    ///   - valueScale: 取色后的明度倍数。
    public static func sample(
        _ image: CGImage,
        region: CGRect? = nil,
        saturate: CGFloat = 1,
        valueScale: CGFloat = 1
    ) -> LayoutColor {
        guard let raster = downsample(image, maxEdge: 240, region: region),
              raster.width > 0, raster.height > 0 else { return .black }

        let pixelCount = raster.width * raster.height

        // 隔点抽样。注意这里乘 3 是照搬 Python 版 `flat.shape[0] * flat.shape[1]`
        // （reshape(-1, 3) 之后 shape 是 (像素数, 3)），所以实际步长是像素数的 3 倍关系。
        let step = max(1, (pixelCount * 3) / 40000)

        var pool: [(Double, Double, Double)] = []
        pool.reserveCapacity(pixelCount / step + 1)
        var index = 0
        while index < pixelCount {
            let offset = index * 4
            pool.append((
                Double(raster.bytes[offset]) / 255,
                Double(raster.bytes[offset + 1]) / 255,
                Double(raster.bytes[offset + 2]) / 255))
            index += step
        }
        guard !pool.isEmpty else { return .black }

        // 丢掉死黑 / 死白；保留得太少就整张都算。
        let kept = pool.filter { pixel in
            let maximum = max(pixel.0, max(pixel.1, pixel.2))
            return maximum > 0.12 && maximum < 0.97
        }
        let working = Double(kept.count) >= 0.15 * Double(pool.count) ? kept : pool

        // 量化：每通道 8 档，拼成一个 0–511 的簇号。
        var counts: [Int: Int] = [:]
        var keys: [Int] = []
        keys.reserveCapacity(working.count)
        for pixel in working {
            let key = bucket(pixel.0) * 64 + bucket(pixel.1) * 8 + bucket(pixel.2)
            keys.append(key)
            counts[key, default: 0] += 1
        }

        // 出现最多的 3 个簇。并列时按簇号升序取靠后的 —— 与 numpy 的
        // `uniq[np.argsort(counts)[-3:]]` 行为一致。
        let top = counts
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value < rhs.value
            }
            .suffix(3)
            .map(\.key)
        let topSet = Set(top)

        var sum = (0.0, 0.0, 0.0)
        var used = 0
        for (offset, key) in keys.enumerated() where topSet.contains(key) {
            let pixel = working[offset]
            sum.0 += pixel.0
            sum.1 += pixel.1
            sum.2 += pixel.2
            used += 1
        }
        guard used > 0 else { return .black }

        var color = (sum.0 / Double(used), sum.1 / Double(used), sum.2 / Double(used))
        if saturate != 1 || valueScale != 1 {
            color = adjust(
                color,
                saturate: Double(saturate),
                valueScale: Double(valueScale))
        }
        return LayoutColor(
            red: roundToByte(color.0),
            green: roundToByte(color.1),
            blue: roundToByte(color.2))
    }

    // MARK: - 内部

    /// 量化到 8 档（0–7）。
    private static func bucket(_ value: Double) -> Int {
        min(max(Int((value * 8).rounded(.down)), 0), 7)
    }

    /// Python `int(round(x * 255))`：round 用的是银行家舍入。
    private static func roundToByte(_ value: Double) -> Int {
        Int((value * 255).rounded(.toNearestOrEven))
    }

    struct Raster {
        let width: Int
        let height: Int
        /// RGBA8，行优先，原点在左上角。
        let bytes: [UInt8]
    }

    /// 按 cover 之外的「等比缩到长边不超过 maxEdge」重采样，可选先按相对坐标裁一块。
    static func downsample(_ image: CGImage, maxEdge: Int, region: CGRect?) -> Raster? {
        let sourceWidth = CGFloat(image.width)
        let sourceHeight = CGFloat(image.height)
        guard sourceWidth >= 1, sourceHeight >= 1 else { return nil }

        // Python 的 crop 用 int() 截断，不是四舍五入。
        var crop = CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight)
        if let region {
            let x = (region.minX * sourceWidth).rounded(.towardZero)
            let y = (region.minY * sourceHeight).rounded(.towardZero)
            let maxX = ((region.minX + region.width) * sourceWidth).rounded(.towardZero)
            let maxY = ((region.minY + region.height) * sourceHeight).rounded(.towardZero)
            crop = CGRect(
                x: x, y: y,
                width: max(1, maxX - x),
                height: max(1, maxY - y))
        }

        // thumbnail() 只缩小、不放大。
        var targetWidth = crop.width
        var targetHeight = crop.height
        let longest = max(crop.width, crop.height)
        if longest > CGFloat(maxEdge) {
            let scale = CGFloat(maxEdge) / longest
            targetWidth = crop.width * scale
            targetHeight = crop.height * scale
        }
        let width = max(1, Int(targetWidth.rounded()))
        let height = max(1, Int(targetHeight.rounded()))

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        context.interpolationQuality = .high
        // 翻成左上原点，跟 PIL 的坐标一致。
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        let scaleX = CGFloat(width) / crop.width
        let scaleY = CGFloat(height) / crop.height
        drawUpright(
            image,
            in: CGRect(
                x: -crop.minX * scaleX,
                y: -crop.minY * scaleY,
                width: sourceWidth * scaleX,
                height: sourceHeight * scaleY),
            context: context)

        guard let data = context.data else { return nil }
        let byteCount = width * height * 4
        let buffer = UnsafeRawBufferPointer(start: data, count: byteCount)
        return Raster(width: width, height: height, bytes: [UInt8](buffer))
    }

    /// 在「y 向下」的上下文里正着画一张图。
    static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: - HSV

    /// 对应 Python 的 `colorsys.rgb_to_hsv` → 调 s / v → `hsv_to_rgb`。
    static func adjust(
        _ color: (Double, Double, Double),
        saturate: Double,
        valueScale: Double
    ) -> (Double, Double, Double) {
        let (red, green, blue) = color
        let maximum = max(red, max(green, blue))
        let minimum = min(red, min(green, blue))
        let delta = maximum - minimum

        var hue: Double = 0
        if delta > 0 {
            if maximum == red {
                hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
                if green < blue { hue += 6 }
            } else if maximum == green {
                hue = (blue - red) / delta + 2
            } else {
                hue = (red - green) / delta + 4
            }
            hue /= 6
        }
        let saturation = maximum == 0 ? 0 : delta / maximum

        let newSaturation = min(1, saturation * saturate)
        let newValue = min(1, max(0, maximum * valueScale))

        guard newSaturation > 0 else { return (newValue, newValue, newValue) }
        let sector = (hue - hue.rounded(.down)) * 6
        let index = Int(sector.rounded(.down))
        let fraction = sector - Double(index)
        let p = newValue * (1 - newSaturation)
        let q = newValue * (1 - newSaturation * fraction)
        let t = newValue * (1 - newSaturation * (1 - fraction))

        switch index % 6 {
        case 0: return (newValue, t, p)
        case 1: return (q, newValue, p)
        case 2: return (p, newValue, t)
        case 3: return (p, q, newValue)
        case 4: return (t, p, newValue)
        default: return (newValue, p, q)
        }
    }
}
