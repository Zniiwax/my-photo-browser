import Foundation

/// 通用的小格式化工具（放在 Core 里，App 层和排版层共用）。
public enum MediaFormat {

    /// 字节数 → 人看的字符串（`1.2 GB`）。
    public static func bytes(_ size: Int64) -> String {
        guard size > 0 else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(size)
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0
            ? "\(Int(value)) \(units[index])"
            : String(format: "%.1f %@", value, units[index])
    }
}
