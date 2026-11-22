import Foundation
import CoreGraphics

/// 8bit RGB 颜色，对应 Python 版里的 `(r, g, b)` 三元组。
public struct LayoutColor: Sendable, Equatable {
    public var red: Int
    public var green: Int
    public var blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = min(max(red, 0), 255)
        self.green = min(max(green, 0), 255)
        self.blue = min(max(blue, 0), 255)
    }

    /// `#RRGGBB`，和 Python 版 `"#%02X%02X%02X"` 的输出一致。
    public var hex: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    /// 解析 `#RGB` / `#RRGGBB`（`#` 可省略）。
    public init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespaces).lowercased()
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 3 {
            value = value.map { "\($0)\($0)" }.joined()
        }
        guard value.count == 6, let number = Int(value, radix: 16) else { return nil }
        self.init(
            red: (number >> 16) & 0xFF,
            green: (number >> 8) & 0xFF,
            blue: number & 0xFF)
    }

    public var cgColor: CGColor {
        CGColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: 1)
    }

    /// 带透明度的版本（相框的渐隐压暗层要用来做渐变）。
    public func cgColor(alpha: CGFloat) -> CGColor {
        CGColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: min(max(alpha, 0), 1))
    }

    public static let black = LayoutColor(red: 0, green: 0, blue: 0)
    public static let white = LayoutColor(red: 255, green: 255, blue: 255)
    /// 胶片条的条缝底色（Python 版 `--bg-color` 默认 `#121212`）。
    public static let seam = LayoutColor(red: 0x12, green: 0x12, blue: 0x12)
    /// 散落拼贴渐变底的上端（Python 版 `--bg-top` 默认 `#0E0E0E`）。
    public static let gradientTop = LayoutColor(red: 0x0E, green: 0x0E, blue: 0x0E)
    /// 散落拼贴渐变底的下端（Python 版 `--bg-bottom` 默认 `#B8B8B8`）。
    public static let gradientBottom = LayoutColor(red: 0xB8, green: 0xB8, blue: 0xB8)
    /// 画布底色（PhotoLayout-mini 的 `PAPER`）。长图拼接的段缝就是这个颜色。
    public static let paper = LayoutColor(red: 0xF2, green: 0xF1, blue: 0xED)

    /// 按 HSV 微调：两个倍数都是 1.0 时原样返回。
    /// 用来从主色派生一组同族色（更亮 / 更暗 / 更浓 / 更淡）。
    public func adjusted(saturate: CGFloat = 1, valueScale: CGFloat = 1) -> LayoutColor {
        let (red, green, blue) = BlockColorSampler.adjust(
            (Double(self.red) / 255, Double(self.green) / 255, Double(self.blue) / 255),
            saturate: Double(saturate),
            valueScale: Double(valueScale))
        return LayoutColor(
            red: Int((red * 255).rounded(.toNearestOrEven)),
            green: Int((green * 255).rounded(.toNearestOrEven)),
            blue: Int((blue * 255).rounded(.toNearestOrEven)))
    }
}
