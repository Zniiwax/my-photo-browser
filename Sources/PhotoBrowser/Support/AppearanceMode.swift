import AppKit
import SwiftUI

/// 全局外观：跟随系统 / 浅色 / 深色。
///
/// 作用在 `NSApp.appearance` 上 —— 改一处，所有窗口、sheet、菜单和 SwiftUI 的语义色
/// 一起跟着变。查看器那套原本写死的深色（lightbox）也换成了主题，所以它同样吃这个设置。
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// nil = 不指定，跟随系统。
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func apply() {
        NSApp.appearance = appearance
    }
}
