import Foundation
import CoreGraphics

/// 把手写的「黑字白底」图抠成透明底。
///
/// 输入可以是 AI 生的手写字，也可以是用户自己拍/扫的手写稿 —— 只要墨是深的、纸是浅的就行。
///
/// 关键在**白点是估出来的，不是写死的**：真实素材（尤其生图模型产出的）是「拍下来的纸」，
/// 底色偏灰还带纸纹，按 255 去减会留下一层噪点。这里取亮度直方图上半段的峰值当纸面。
///
/// 墨的浓淡直接映射成 alpha（`alpha = 纸面亮度 − 当前亮度`），所以飞白、枯笔这些连续灰度
/// 会变成真正的半透明，而不是被二值化成硬边 —— 这正是整条管线坚持「生成灰度图」而不走
/// 绿幕、也不用模型原生透明输出的原因。抠出来的图**是黑的**（预乘），没指定颜色时
/// 就是墨色；要换色由渲染层用 `sourceIn` 上色，不必重抠。
public enum HandwritingMatte {

    public struct Options: Sendable {
        /// 离纸面多近算背景。这一段直接判成全透明，用来灭纸纹。
        public var noiseCut: Double = 18
        /// 墨色增益：把最深的墨拉到满 alpha。
        public var gain: Double = 1.1
        /// 低于这个 alpha 的像素不算「有墨」，只参与包围盒计算。
        public var alphaFloor: Double = 8
        /// 裁边后四边留的余量，占素材长边的比例。
        public var padding: Double = 0.015

        public init() {}
    }

    /// 黑字白底 → 透明底（黑色预乘）。整页空白时返回 nil —— 那种情况该报错，不该贴一张空图。
    public static func matte(_ image: CGImage, options: Options = Options()) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let buffer = context.data else { return nil }

        // 位图上下文里 `draw` 出来的就是图像本身的朝向（第 0 行 = 图的最上面一行），
        // 所以下面的坐标可以直接当图像坐标用，不用再翻一次。
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = buffer.assumingMemoryBound(to: UInt8.self)

        // 1. 估纸面亮度：直方图上半段的峰值。
        var histogram = [Int](repeating: 0, count: 256)
        var luminance = [UInt8](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let offset = index * 4
            let value = Int((0.2126 * Double(pixels[offset])
                + 0.7152 * Double(pixels[offset + 1])
                + 0.0722 * Double(pixels[offset + 2])).rounded())
            let clamped = min(max(value, 0), 255)
            luminance[index] = UInt8(clamped)
            histogram[clamped] += 1
        }
        var white = 255
        var peak = 0
        for value in 128..<256 where histogram[value] > peak {
            peak = histogram[value]
            white = value
        }

        // 2. 逐像素算 alpha，同时收包围盒。
        let span = Double(max(1, white - Int(options.noiseCut)))
        let scale = 255 / span * options.gain
        var alpha = [UInt8](repeating: 0, count: width * height)
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for index in 0..<(width * height) {
            let ink = Double(white - Int(luminance[index])) - options.noiseCut
            guard ink > 0 else { continue }
            let value = UInt8(min(255, max(0, (ink * scale).rounded())))
            alpha[index] = value
            guard Double(value) > options.alphaFloor else { continue }
            let x = index % width
            let y = index / width
            if x < minX { minX = x }
            if x > maxX { maxX = x }
            if y < minY { minY = y }
            if y > maxY { maxY = y }
        }
        guard maxX >= 0 else { return nil }

        // 3. 裁到墨迹范围，四边留一点余量（不然描边/阴影会被切）。
        let pad = Int((Double(max(width, height)) * options.padding).rounded())
        minX = max(0, minX - pad)
        minY = max(0, minY - pad)
        maxX = min(width - 1, maxX + pad)
        maxY = min(height - 1, maxY + pad)
        let cropWidth = maxX - minX + 1
        let cropHeight = maxY - minY + 1

        // 4. 写出透明底：黑色预乘（R=G=B=0，A=alpha），宽度就是 alpha。
        guard let output = CGContext(
            data: nil, width: cropWidth, height: cropHeight,
            bitsPerComponent: 8, bytesPerRow: cropWidth * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let outputBuffer = output.data else { return nil }
        let outputPixels = outputBuffer.assumingMemoryBound(to: UInt8.self)
        outputPixels.initialize(repeating: 0, count: cropWidth * cropHeight * 4)
        for y in 0..<cropHeight {
            let sourceRow = (minY + y) * width + minX
            let targetRow = y * cropWidth * 4
            for x in 0..<cropWidth {
                // 预乘黑：前三通道本来就是 0，只写 alpha。
                outputPixels[targetRow + x * 4 + 3] = alpha[sourceRow + x]
            }
        }
        return output.makeImage()
    }

    /// 素材的宽高比（宽 ÷ 高）。选完素材要按它算摆放尺寸。
    public static func aspect(of image: CGImage) -> CGFloat {
        guard image.height > 0 else { return 1 }
        return CGFloat(image.width) / CGFloat(image.height)
    }
}
