import Foundation

/// 删除当前照片之后，查看器应该落到哪一张。
///
/// 规则和系统相册一致：先往后找第一张没被删掉的；如果后面都删光了，
/// 就往前退；整批都被删光则返回 nil（调用方据此关掉查看器）。
public enum ViewerAdvance {

    /// - Parameters:
    ///   - id: 当前正在看的条目 id。
    ///   - removed: 这一批会被删掉的条目 id。
    ///   - ordered: 当前展示顺序（与瀑布流一致）。
    public static func survivor(
        after id: String,
        removing removed: Set<String>,
        in ordered: [MediaItem]
    ) -> String? {
        guard let index = ordered.firstIndex(where: { $0.id == id }) else { return nil }
        if let next = ordered[index...].first(where: { !removed.contains($0.id) }) {
            return next.id
        }
        return ordered[..<index].last(where: { !removed.contains($0.id) })?.id
    }
}
