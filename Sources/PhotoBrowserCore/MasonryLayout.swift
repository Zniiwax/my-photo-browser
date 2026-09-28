import Foundation
import CoreGraphics

/// 一次瀑布流布局的计算结果。
public struct MasonryLayout: Sendable, Equatable {
    public let columnCount: Int
    public let columnWidth: CGFloat
    public let spacing: CGFloat
    public let pageMargin: CGFloat
    /// 每个条目在瀑布流中的高度（与 items 下标一一对应）。
    public let itemHeights: [CGFloat]
    /// 每一列包含的 items 下标。
    public let columns: [[Int]]
    /// 每一列的总高度。
    public let columnHeights: [CGFloat]
    /// 内容总高度（不含底部间距）。
    public let totalHeight: CGFloat

    public static let empty = MasonryLayout(
        columnCount: 1, columnWidth: 0, spacing: 0, pageMargin: 0,
        itemHeights: [], columns: [[]], columnHeights: [0], totalHeight: 0)
}

/// 瀑布流的显示密度：只影响列宽与间距，不改变内容与顺序。
public enum MasonryDensity: String, CaseIterable, Sendable, Identifiable {
    case compact
    case standard
    case large

    public var id: String { rawValue }

    /// 最小列宽（实际列宽会按窗口宽度均分后略大一些）。
    public var minColumnWidth: CGFloat {
        switch self {
        case .compact: return 240
        case .standard: return 300
        case .large: return 380
        }
    }

    /// 图片间距。
    public var spacing: CGFloat {
        switch self {
        case .compact: return 10
        case .standard: return 14
        case .large: return 18
        }
    }
}

/// 瀑布流布局引擎：优先放入当前最矮的一列，从而在保持内容顺序的前提下让各列高度接近。
///
/// 这是纯函数实现，便于单元测试；UI 层按“每列一个 LazyVStack”的方式渲染，
/// 从而天然获得懒加载（只加载视口附近的缩略图）。
public enum MasonryLayoutEngine {

    public static let defaultMinColumnWidth: CGFloat = 240
    public static let defaultSpacing: CGFloat = 10
    public static let defaultPageMargin: CGFloat = 32

    public static func columnCount(
        forWidth width: CGFloat,
        minColumnWidth: CGFloat = defaultMinColumnWidth,
        spacing: CGFloat = defaultSpacing,
        pageMargin: CGFloat = defaultPageMargin
    ) -> Int {
        let usable = width - pageMargin * 2
        guard usable > 0, usable.isFinite else { return 1 }
        guard minColumnWidth > 0 else { return 1 }
        let count = Int(floor((usable + spacing) / (minColumnWidth + spacing)))
        return max(1, count)
    }

    public static func columnWidth(
        forWidth width: CGFloat,
        columns: Int,
        spacing: CGFloat = defaultSpacing,
        pageMargin: CGFloat = defaultPageMargin
    ) -> CGFloat {
        let usable = width - pageMargin * 2
        guard usable > 0, usable.isFinite else { return 0 }
        let n = max(1, columns)
        let gaps = CGFloat(n - 1) * spacing
        return max(1, (usable - gaps) / CGFloat(n))
    }

    public static func cellHeight(for item: MediaItem, columnWidth: CGFloat) -> CGFloat {
        let aspect = item.layoutAspectRatio
        guard aspect > 0, columnWidth > 0 else { return columnWidth }
        return columnWidth / aspect
    }

    /// 格子下方那两行说明（文件名 + 分辨率 · 大小）占的高度。
    ///
    /// 放在 `layout` 里加、不并进 `cellHeight` —— 后者是「照片本身的高度」，
    /// 单测和排版面板都按这个语义在用。
    public static let captionHeight: CGFloat = 36

    public static func layout(
        items: [MediaItem],
        width: CGFloat,
        minColumnWidth: CGFloat = defaultMinColumnWidth,
        spacing: CGFloat = defaultSpacing,
        pageMargin: CGFloat = defaultPageMargin
    ) -> MasonryLayout {
        let columns = columnCount(
            forWidth: width, minColumnWidth: minColumnWidth,
            spacing: spacing, pageMargin: pageMargin)
        let width = columnWidth(
            forWidth: width, columns: columns,
            spacing: spacing, pageMargin: pageMargin)

        guard !items.isEmpty else {
            return MasonryLayout(
                columnCount: columns, columnWidth: width, spacing: spacing, pageMargin: pageMargin,
                itemHeights: [], columns: Array(repeating: [], count: columns),
                columnHeights: Array(repeating: 0, count: columns), totalHeight: 0)
        }

        var heights = [CGFloat](repeating: 0, count: columns)
        var buckets = [[Int]](repeating: [], count: columns)
        var itemHeights = [CGFloat](repeating: 0, count: items.count)

        for (index, item) in items.enumerated() {
            let height = cellHeight(for: item, columnWidth: width) + captionHeight
            itemHeights[index] = height

            var target = 0
            if columns > 1 {
                for column in 1..<columns where heights[column] < heights[target] - 0.001 {
                    target = column
                }
            }

            buckets[target].append(index)
            heights[target] += height + spacing
        }

        let totalHeight = max(0, (heights.max() ?? 0) - spacing)
        return MasonryLayout(
            columnCount: columns,
            columnWidth: width,
            spacing: spacing,
            pageMargin: pageMargin,
            itemHeights: itemHeights,
            columns: buckets,
            columnHeights: heights.map { max(0, $0 - spacing) },
            totalHeight: totalHeight)
    }

    /// 根据滚动偏移估算“顶部条目”的下标，用于恢复浏览位置。
    public static func itemIndex(atOffset y: CGFloat, in layout: MasonryLayout) -> Int {
        guard !layout.columns.isEmpty, !layout.itemHeights.isEmpty else { return 0 }
        var best: Int?
        let offset = max(0, y)

        for column in layout.columns {
            var current: CGFloat = 0
            for index in column {
                let height = index < layout.itemHeights.count ? layout.itemHeights[index] : 0
                if current + height >= offset {
                    best = min(best ?? index, index)
                    break
                }
                current += height + layout.spacing
            }
        }
        return best ?? 0
    }
}
