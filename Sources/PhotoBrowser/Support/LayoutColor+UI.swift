import SwiftUI
import AppKit
import PhotoBrowserCore

extension LayoutColor {

    var swiftUIColor: Color {
        Color(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255)
    }

    /// 从 SwiftUI Color 取回 sRGB 分量。系统调色板给的颜色可能在任何色彩空间里，
    /// 所以先转成 sRGB 再取分量。
    init(_ color: Color) {
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(
            red: Int((resolved.redComponent * 255).rounded(.toNearestOrEven)),
            green: Int((resolved.greenComponent * 255).rounded(.toNearestOrEven)),
            blue: Int((resolved.blueComponent * 255).rounded(.toNearestOrEven)))
    }

    /// 从主色派生的一组同族色：原色 + 更亮 / 更暗 / 更浓 / 更淡。
    /// 走 HSV 调整，保证点出来的不会跳出同一个色系。
    var familyVariants: [LayoutColor] {
        [
            self,
            adjusted(valueScale: 1.35),
            adjusted(valueScale: 0.72),
            adjusted(saturate: 1.45),
            adjusted(saturate: 0.45),
            adjusted(saturate: 1.2, valueScale: 0.85)
        ]
    }
}
