import Foundation
import CoreGraphics

/// 横竖混拼的几何：每张照片保持自己的宽高比，不裁边、不拉伸。
///
/// 两种模式：
/// - 固定画幅（默认）：给定目标画布 1:1 / 16:9 等，行内照片共用一个缩放系数铺满宽度，
///   各行高度可以不同；搜索一个缩放系数让总高度尽量贴近目标高度。
/// - 原图尺寸：`native = true`，缩放系数恒为 1，按「尽量往上、其次往左」把每张照片
///   塞进已放照片留下的空隙（紧凑装箱），画布由包围盒决定。后面的小图会回头填前面的空白，
///   而不是只在当前行排队。这才真正保留 6K 原图的细节，代价是成品可能很大，所以有单边/总像素上限。
///
/// 和 `StitchLayout` 一样，这里只算整数几何，不画任何像素。
public enum MixedPackLayout {

    public struct Placement: Equatable, Sendable {
        public let index: Int
        public let rect: CGRect

        public init(index: Int, rect: CGRect) {
            self.index = index
            self.rect = rect
        }
    }

    public struct Geometry: Equatable, Sendable {
        public let canvasSize: CGSize
        public let placements: [Placement]
        public let rowCount: Int
        /// 固定画幅模式下最后采用的缩放系数。
        public let effectiveScale: CGFloat
        /// 原图尺寸模式触发了单边/总像素上限，已整体等比缩小。
        public let clamped: Bool

        public init(
            canvasSize: CGSize,
            placements: [Placement],
            rowCount: Int,
            effectiveScale: CGFloat,
            clamped: Bool
        ) {
            self.canvasSize = canvasSize
            self.placements = placements
            self.rowCount = rowCount
            self.effectiveScale = effectiveScale
            self.clamped = clamped
        }
    }

    private struct Row: Sendable {
        let indices: [Int]
        let rects: [CGRect]
        let height: CGFloat
    }

    /// 原图尺寸模式的硬上限。超过就整张等比缩小，避免画不出/存不下。
    public static let nativeExportEdge: CGFloat = 16384
    public static let nativeExportPixels: CGFloat = 100_000_000
    public static let nativePreviewEdge: CGFloat = 4096
    public static let nativePreviewPixels: CGFloat = 4_000_000

    public static func geometry(
        sourceSizes: [CGSize],
        targetSize: CGSize?,
        gap: CGFloat,
        padding: CGFloat,
        native: Bool,
        preview: Bool = false
    ) -> Geometry {
        let sizes = sourceSizes.map {
            CGSize(width: max(1, $0.width), height: max(1, $0.height))
        }
        guard !sizes.isEmpty else {
            return Geometry(
                canvasSize: .zero, placements: [], rowCount: 0,
                effectiveScale: 1, clamped: false)
        }
        return native
            ? nativeGeometry(sizes: sizes, gap: gap, padding: padding, preview: preview)
            : fixedGeometry(sizes: sizes, target: targetSize, gap: gap, padding: padding)
    }

    // MARK: - 固定画幅

    private static func fixedGeometry(
        sizes: [CGSize],
        target: CGSize?,
        gap: CGFloat,
        padding: CGFloat
    ) -> Geometry {
        let target = target ?? CGSize(width: 1080, height: 1080)
        let width = max(1, target.width)
        let height = max(1, target.height)
        let realGap = max(0, gap) * width
        let realPadding = max(0, padding) * width
        let usable = max(1, width - 2 * realPadding)
        let totalWidth = sizes.reduce(CGFloat(0)) { $0 + $1.width }
        let widest = sizes.map(\.width).max() ?? 1

        // 小到全部塞进一行，大到最宽的那张单独占满一行。
        var upper = max(0.000001, usable / widest)
        var lower = max(0.000001, (usable - CGFloat(sizes.count - 1) * realGap) / totalWidth)
        if lower > upper { lower = upper / 2 }

        var best: (scale: CGFloat, height: CGFloat, rows: [Row])?
        for _ in 0..<48 {
            let scale = sqrt(lower * upper)
            let rows = pack(sizes: sizes, scale: scale, usableWidth: usable, gap: realGap)
            let contentHeight = rows.reduce(CGFloat(0)) { $0 + $1.height }
                + CGFloat(max(0, rows.count - 1)) * realGap
            let total = contentHeight + 2 * realPadding
            if best == nil || abs(total - height) < abs(best!.height - height) {
                best = (scale, total, rows)
            }
            if total < height { lower = scale } else { upper = scale }
        }
        guard let best else {
            return Geometry(
                canvasSize: CGSize(width: width, height: height),
                placements: [], rowCount: 0, effectiveScale: 1, clamped: false)
        }

        let contentHeight = best.rows.reduce(CGFloat(0)) { $0 + $1.height }
            + CGFloat(max(0, best.rows.count - 1)) * realGap
        let canvasHeight = max(height, contentHeight + 2 * realPadding)
        let top = max(realPadding, (canvasHeight - contentHeight) / 2)

        var placements: [Placement] = []
        var rowY = top
        for row in best.rows {
            for (position, rect) in row.rects.enumerated() {
                placements.append(Placement(
                    index: row.indices[position],
                    rect: CGRect(
                        x: rect.minX + realPadding,
                        y: rowY,
                        width: rect.width,
                        height: rect.height)))
            }
            rowY += row.height + realGap
        }
        return Geometry(
            canvasSize: CGSize(width: width, height: canvasHeight),
            placements: placements,
            rowCount: best.rows.count,
            effectiveScale: best.scale,
            clamped: false)
    }

    /// 给定全局缩放系数，按「行内共缩放、行宽铺满可用宽度」贪心切行。
    private static func pack(
        sizes: [CGSize],
        scale: CGFloat,
        usableWidth: CGFloat,
        gap: CGFloat
    ) -> [Row] {
        var rows: [Row] = []
        var indices: [Int] = []
        for (index, size) in sizes.enumerated() {
            if !indices.isEmpty {
                let projected = indices.reduce(CGFloat(0)) { $0 + sizes[$1].width * scale }
                    + CGFloat(indices.count - 1) * gap + size.width * scale
                if projected > usableWidth {
                    rows.append(makeRow(indices: indices, sizes: sizes, scale: scale,
                                        usableWidth: usableWidth, gap: gap))
                    indices = []
                }
            }
            indices.append(index)
        }
        if !indices.isEmpty {
            rows.append(makeRow(indices: indices, sizes: sizes, scale: scale,
                                usableWidth: usableWidth, gap: gap))
        }
        return rows
    }

    private static func makeRow(
        indices: [Int],
        sizes: [CGSize],
        scale: CGFloat,
        usableWidth: CGFloat,
        gap: CGFloat
    ) -> Row {
        let sourceWidth = indices.reduce(CGFloat(0)) { $0 + sizes[$1].width }
        let rowScale = min(scale, (usableWidth - CGFloat(indices.count - 1) * gap) / sourceWidth)
        let tallest = indices.map { sizes[$0].height }.max() ?? 1
        var rects: [CGRect] = []
        var x = CGFloat(0)
        for index in indices {
            let width = rowScale * sizes[index].width
            let height = rowScale * sizes[index].height
            rects.append(CGRect(x: x, y: 0, width: width, height: height))
            x += width + gap
        }
        return Row(indices: indices, rects: rects, height: rowScale * tallest)
    }

    // MARK: - 原图尺寸

    /// 一张已放好的照片，装箱时按它的四条边生成候选落点。
    private struct Packed {
        let index: Int
        let rect: CGRect
    }

    private static func nativeGeometry(
        sizes: [CGSize],
        gap: CGFloat,
        padding: CGFloat,
        preview: Bool
    ) -> Geometry {
        let widest = sizes.map(\.width).max() ?? 1
        let realGap = max(0, gap) * widest
        let realPadding = max(0, padding) * widest

        // 宽度仍取「两张最宽的照片」，跟原来的画布感觉一致；差别在于不再顺序分行，
        // 而是每张都回头找空档。宽度不再搜索 —— 窄宽度会把竖图挤到下一行，
        // 表面省了面积，实际上把用户想填的那个空档又留了出来。
        let maxWidth = widest * 2 + 2 * realPadding
        guard let packed = pack(sizes: sizes, maxWidth: maxWidth,
                                gap: realGap, padding: realPadding) else {
            return Geometry(
                canvasSize: .zero, placements: [], rowCount: 0,
                effectiveScale: 1, clamped: false)
        }
        var placements = packed.map {
            Placement(index: $0.index, rect: $0.rect)
        }
        var canvasSize = boundingBox(of: packed, padding: realPadding)
        let rowCount = Set(placements.map { Int($0.rect.minY) }).count

        let edge = preview ? nativePreviewEdge : nativeExportEdge
        let pixels = preview ? nativePreviewPixels : nativeExportPixels
        var factor = CGFloat(1)
        if max(canvasSize.width, canvasSize.height) > edge {
            factor = min(factor, edge / max(canvasSize.width, canvasSize.height))
        }
        if canvasSize.width * canvasSize.height > pixels {
            // 留 0.5% 余量：后面各边都要取整，不预留的话会略微越过上限。
            factor = min(factor, sqrt(pixels * 0.995 / (canvasSize.width * canvasSize.height)))
        }
        let clamped = factor < 0.999
        if clamped {
            canvasSize = CGSize(
                width: max(1, (canvasSize.width * factor).rounded()),
                height: max(1, (canvasSize.height * factor).rounded()))
            placements = placements.map { item in
                Placement(index: item.index, rect: CGRect(
                    x: (item.rect.minX * factor).rounded(),
                    y: (item.rect.minY * factor).rounded(),
                    width: max(1, (item.rect.width * factor).rounded()),
                    height: max(1, (item.rect.height * factor).rounded())))
            }
        }
        return Geometry(
            canvasSize: canvasSize,
            placements: placements,
            rowCount: rowCount,
            effectiveScale: factor,
            clamped: clamped)
    }

    /// 紧凑装箱：按输入顺序逐张放，每张都在「已放照片的边」里挑最靠上、再最靠左的落点。
    ///
    /// 候选落点只取已放矩形的四条边 ± gap，加左上原点。候选数量与张数线性相关，
    /// 局部冲突检测也是线性，几十张的规模开销可以忽略；不引入随机，结果稳定可单测。
    /// 返回 nil 表示这个宽度装不下（有照片比 maxWidth 还宽）。
    private static func pack(
        sizes: [CGSize],
        maxWidth: CGFloat,
        gap: CGFloat,
        padding: CGFloat
    ) -> [Packed]? {
        var placed: [Packed] = []
        for (index, size) in sizes.enumerated() {
            var candidateX: [CGFloat] = [padding]
            var candidateY: [CGFloat] = [padding]
            for item in placed {
                candidateX.append(item.rect.maxX + gap)
                candidateX.append(item.rect.minX - size.width - gap)
                candidateY.append(item.rect.maxY + gap)
                candidateY.append(item.rect.minY - size.height - gap)
            }
            var best: CGPoint?
            for x in candidateX {
                guard x >= padding - 0.5, x + size.width + padding <= maxWidth + 0.5 else {
                    continue
                }
                for y in candidateY where y >= padding - 0.5 {
                    let rect = CGRect(x: x, y: y, width: size.width, height: size.height)
                    if placed.contains(where: { $0.rect.insetBy(dx: -gap + 0.5, dy: -gap + 0.5)
                        .intersects(rect) }) { continue }
                    // 先往上塞，再往左塞 —— 竖图填横图右边的空档就是这么来的。
                    if let current = best {
                        if y < current.y - 0.5 || (abs(y - current.y) <= 0.5 && x < current.x) {
                            best = CGPoint(x: x, y: y)
                        }
                    } else {
                        best = CGPoint(x: x, y: y)
                    }
                }
            }
            guard let spot = best else { return nil }
            placed.append(Packed(
                index: index,
                rect: CGRect(x: spot.x, y: spot.y, width: size.width, height: size.height)))
        }
        return placed
    }

    private static func boundingBox(of packed: [Packed], padding: CGFloat) -> CGSize {
        let maxX = packed.map(\.rect.maxX).max() ?? 0
        let maxY = packed.map(\.rect.maxY).max() ?? 0
        return CGSize(
            width: max(1, (maxX + padding).rounded()),
            height: max(1, (maxY + padding).rounded()))
    }
}
