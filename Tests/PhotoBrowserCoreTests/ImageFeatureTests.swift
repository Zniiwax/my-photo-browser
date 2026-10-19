import XCTest
@testable import PhotoBrowserCore

/// 相似度这块是纯算术，所以测试也用**手造向量**：
/// 不依赖真实照片、不依赖 Vision，算错了当场红。
final class ImageFeatureTests: XCTestCase {

    /// 按库里存的格式（float16）编码一份。
    private func encode(_ values: [Float]) -> Data {
        let halves = values.map { Float16($0) }
        return halves.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    func testDecodeRoundTrip() {
        let values: [Float] = [1, -2.5, 0, 3.25]
        let decoded = ImageFeature.decode(encode(values))
        XCTAssertEqual(decoded.count, values.count)
        for (index, value) in values.enumerated() {
            XCTAssertEqual(decoded[index], value, accuracy: 0.01, "float16 会有小误差，但不该差很多")
        }
    }

    func testDistanceBasics() {
        // 同一个向量：距离 0。
        XCTAssertEqual(ImageFeature.distance([1, 2, 3], [1, 2, 3]), 0, accuracy: 0.0001)
        // 3-4-5 直角三角形：欧氏距离就是 5。
        XCTAssertEqual(ImageFeature.distance([0, 0], [3, 4]), 5, accuracy: 0.0001)
        // 对称。
        XCTAssertEqual(
            ImageFeature.distance([1, 5], [4, 1]),
            ImageFeature.distance([4, 1], [1, 5]),
            accuracy: 0.0001)
        // 维度不同按短的算，不崩。
        XCTAssertEqual(ImageFeature.distance([1, 2, 3], [1, 2]), 0, accuracy: 0.0001)
        XCTAssertEqual(ImageFeature.distance([], []), .infinity)
    }

    func testNearestSortsAndLimits() {
        let anchor: [Float] = [0, 0]
        let candidates: [String: [Float]] = [
            "/c.jpg": [10, 0],   // 距离 10
            "/a.jpg": [0, 0],    // 距离 0（就是锚点自己）
            "/b.jpg": [3, 4],    // 距离 5
        ]
        let hits = SimilaritySearch.nearest(to: anchor, among: candidates, limit: 2)
        XCTAssertEqual(hits.map(\.path), ["/a.jpg", "/b.jpg"], "按距离从近到远，且只取前 2")
        XCTAssertEqual(hits[0].distance, 0, accuracy: 0.0001)
        XCTAssertEqual(hits[1].distance, 5, accuracy: 0.0001)
    }

    func testNearestBreaksTiesByPath() {
        // 距离一样时按路径排 —— 否则每次跑出来的顺序都可能不同，界面上会"自己跳"。
        let hits = SimilaritySearch.nearest(
            to: [0],
            among: ["/z.jpg": [1], "/a.jpg": [1], "/m.jpg": [1]],
            limit: 3)
        XCTAssertEqual(hits.map(\.path), ["/a.jpg", "/m.jpg", "/z.jpg"])
    }

    func testNearestHandlesEmptyInput() {
        XCTAssertTrue(SimilaritySearch.nearest(to: [], among: ["/a.jpg": [1]], limit: 5).isEmpty)
        XCTAssertTrue(SimilaritySearch.nearest(to: [1], among: [:], limit: 5).isEmpty)
        XCTAssertTrue(SimilaritySearch.nearest(to: [1], among: ["/a.jpg": [1]], limit: 0).isEmpty)
    }
}
