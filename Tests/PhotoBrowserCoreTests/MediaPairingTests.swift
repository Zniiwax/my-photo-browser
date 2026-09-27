import XCTest
@testable import PhotoBrowserCore

final class MediaPairingTests: XCTestCase {

    private func items(_ specs: [(String, MediaKind)]) -> [MediaItem] {
        specs.map { TestSupport.makeItem(name: $0.0, kind: $0.1) }
    }

    func testPairsRawWithSameNamedJPEG() {
        let all = items([("IMG_1.JPG", .photo), ("IMG_1.ARW", .raw), ("IMG_2.JPG", .photo)])
        let expanded = MediaPairing.expand(ids: ["/tmp/IMG_1.JPG"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded, ["/tmp/IMG_1.JPG", "/tmp/IMG_1.ARW"])
    }

    func testPairsRawWhenSelectingTheRawSide() {
        let all = items([("IMG_1.JPG", .photo), ("IMG_1.ARW", .raw)])
        let expanded = MediaPairing.expand(ids: ["/tmp/IMG_1.ARW"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded, ["/tmp/IMG_1.JPG", "/tmp/IMG_1.ARW"])
    }

    func testPairingIsCaseInsensitive() {
        let all = items([("IMG_1.JPG", .photo), ("img_1.arw", .raw)])
        let expanded = MediaPairing.expand(ids: ["/tmp/IMG_1.JPG"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded.count, 2)
    }

    func testLeavesLoneJPEGAlone() {
        let all = items([("IMG_1.JPG", .photo), ("IMG_2.ARW", .raw)])
        let expanded = MediaPairing.expand(ids: ["/tmp/IMG_1.JPG"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded, ["/tmp/IMG_1.JPG"], "没有同名 RAW 时不该牵连别的文件")
    }

    func testDoesNotPairVideos() {
        let all = items([("CLIP.MOV", .video), ("CLIP.ARW", .raw)])
        let expanded = MediaPairing.expand(ids: ["/tmp/CLIP.MOV"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded, ["/tmp/CLIP.MOV"])
    }

    func testDoesNotPairAcrossDirectories() {
        let all = [
            MediaItem(url: URL(fileURLWithPath: "/tmp/a/IMG_1.JPG"), kind: .photo),
            MediaItem(url: URL(fileURLWithPath: "/tmp/b/IMG_1.ARW"), kind: .raw)
        ]
        let expanded = MediaPairing.expand(ids: ["/tmp/a/IMG_1.JPG"], in: all, pairRawAndPhoto: true)
        XCTAssertEqual(expanded, ["/tmp/a/IMG_1.JPG"])
    }

    func testDisabledKeepsSelectionUnchanged() {
        let all = items([("IMG_1.JPG", .photo), ("IMG_1.ARW", .raw)])
        let expanded = MediaPairing.expand(ids: ["/tmp/IMG_1.JPG"], in: all, pairRawAndPhoto: false)
        XCTAssertEqual(expanded, ["/tmp/IMG_1.JPG"])
    }

    func testExpandsEveryPairInASelection() {
        let all = items([
            ("IMG_1.JPG", .photo), ("IMG_1.ARW", .raw),
            ("IMG_2.HEIC", .photo), ("IMG_2.DNG", .raw),
            ("IMG_3.JPG", .photo)
        ])
        let expanded = MediaPairing.expand(
            ids: ["/tmp/IMG_1.JPG", "/tmp/IMG_2.HEIC", "/tmp/IMG_3.JPG"],
            in: all,
            pairRawAndPhoto: true)
        XCTAssertEqual(expanded, [
            "/tmp/IMG_1.JPG", "/tmp/IMG_1.ARW",
            "/tmp/IMG_2.HEIC", "/tmp/IMG_2.DNG",
            "/tmp/IMG_3.JPG"
        ])
    }
}
