import Foundation
import Vision
import CoreGraphics

/// 一张照片的分类结果。
public struct PhotoClassification: Sendable {
    /// 英文标签，按置信度从高到低（Apple 的词表，小写、可能带下划线）。
    public let labels: [String]
    /// 768 维特征值（float16），用于相似搜索 / 连拍聚簇。取不到就是 nil。
    public let feature: Data?

    public init(labels: [String], feature: Data?) {
        self.labels = labels
        self.feature = feature
    }
}

/// 用系统自带的 Vision 分类器认「这是什么」。
///
/// 为什么是它：完全在本地跑，不联网、不上传、不花钱、没有 API key；
/// 模型随系统走，1303 个固定类别（`VNClassifyImageRequest`，Revision 2）。
/// 实测单张 20–40 ms（M2）。
public enum PhotoClassifier {

    /// 分类用的最大边长。
    ///
    /// 判断「这是什么」不需要原始分辨率：1024 足够了，而且比解原图快一个数量级
    /// （2400 万像素的图光是解码就要上百毫秒）。
    public static let maxPixelSize = 1024

    /// 置信度低于这个值的不收 —— 词表里绝大多数类别对任何一张图都会给一点点分。
    public static let confidenceThreshold: Float = 0.10

    /// 一张最多留几个标签。够搜索用，也不至于把库撑大。
    public static let maxLabels = 12

    public static func classify(url: URL) -> PhotoClassification? {
        guard let image = ImageLoader.loadImageSync(url: url, maxPixelSize: maxPixelSize) else {
            return nil
        }
        return classify(image: image)
    }

    public static func classify(image: CGImage) -> PhotoClassification? {
        let classifyRequest = VNClassifyImageRequest()
        classifyRequest.revision = VNClassifyImageRequestRevision2
        let featureRequest = VNGenerateImageFeaturePrintRequest()

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([classifyRequest, featureRequest])
        } catch {
            return nil
        }

        let labels = (classifyRequest.results ?? [])
            .filter { $0.confidence >= confidenceThreshold }
            .prefix(maxLabels)
            .map(\.identifier)

        let feature = featureRequest.results?.first.flatMap(encodeFeature)
        return PhotoClassification(labels: Array(labels), feature: feature)
    }

    /// 768 维 float32 → float16。一半体积（10 万张省 150 MB），精度对相似度够用。
    private static func encodeFeature(_ observation: VNFeaturePrintObservation) -> Data? {
        let count = observation.elementCount
        guard count > 0 else { return nil }

        var halves = [Float16](repeating: 0, count: count)
        observation.data.withUnsafeBytes { buffer in
            let floats = buffer.bindMemory(to: Float32.self)
            for index in 0..<min(count, floats.count) {
                halves[index] = Float16(floats[index])
            }
        }
        return halves.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// 把存下来的特征值读回成浮点数组（将来做相似搜索用）。
    public static func decodeFeature(_ data: Data) -> [Float] {
        data.withUnsafeBytes { buffer in
            let halves = buffer.bindMemory(to: Float16.self)
            return halves.map { Float($0) }
        }
    }
}
