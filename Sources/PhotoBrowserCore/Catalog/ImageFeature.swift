import Foundation

/// 特征向量的解码与比较。
///
/// 只做算术，不碰 Vision —— 存的本来就是 `VNGenerateImageFeaturePrintRequest`
/// 那个向量的元素值（逐元素压成 float16），所以自己算 L2 和 Vision 的
/// `computeDistance` 是同一个量，差别只有 float16 那点量化误差。
///
/// 自己算换来的是：纯数据、可单测、不绑系统版本、不把 Vision 拖进这条链路。
public enum ImageFeature {

    /// 把库里的 float16 字节解回浮点数组。
    public static func decode(_ data: Data) -> [Float] {
        data.withUnsafeBytes { buffer in
            buffer.bindMemory(to: Float16.self).map { Float($0) }
        }
    }

    /// 两个特征向量的欧氏距离。维度不一致时按短的算（正常不会发生）。
    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        let count = min(a.count, b.count)
        guard count > 0 else { return .infinity }
        var sum: Float = 0
        for index in 0..<count {
            let delta = a[index] - b[index]
            sum += delta * delta
        }
        return sum.squareRoot()
    }
}

/// 一张「像这张」的结果。
public struct SimilarityHit: Hashable, Sendable {
    public let path: String
    public let distance: Float

    public init(path: String, distance: Float) {
        self.path = path
        self.distance = distance
    }
}

public enum SimilaritySearch {

    /// 按距离从近到远取前 `limit` 张。
    ///
    /// 刻意**不设绝对阈值**：距离的绝对值跨图不可比（一张细节丰富的照片和谁都"不太像"），
    /// 排序才是稳的。所以这里给的是"最像的 N 张"，不是"这些是同一张"。
    /// 阈值那种东西留给连拍去重 —— 那里有"时间相邻"这个额外条件兜底。
    public static func nearest(
        to anchor: [Float],
        among candidates: [String: [Float]],
        limit: Int
    ) -> [SimilarityHit] {
        guard !anchor.isEmpty, limit > 0 else { return [] }
        var hits: [SimilarityHit] = []
        hits.reserveCapacity(candidates.count)
        for (path, feature) in candidates {
            hits.append(SimilarityHit(path: path, distance: ImageFeature.distance(anchor, feature)))
        }
        // 距离相同时按路径排 —— 不然每次跑出来的顺序都可能不一样。
        hits.sort { $0.distance == $1.distance ? $0.path < $1.path : $0.distance < $1.distance }
        return Array(hits.prefix(limit))
    }
}
