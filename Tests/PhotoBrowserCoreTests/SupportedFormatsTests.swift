import XCTest
@testable import PhotoBrowserCore

final class SupportedFormatsTests: XCTestCase {

    func testKindDetection() {
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/IMG_1.JPG")), .photo)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/IMG_1.HEIC")), .photo)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/DSC02715.HIF")), .photo)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/IMG_1.CR3")), .raw)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/IMG_1.dng")), .raw)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/clip.MOV")), .video)
        XCTAssertEqual(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/clip.mp4")), .video)
        XCTAssertNil(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/readme.txt")))
        XCTAssertNil(SupportedFormats.kind(for: URL(fileURLWithPath: "/a/noextension")))
    }

    func testContentTypesAreUsable() {
        let types = SupportedFormats.contentTypes
        XCTAssertFalse(types.isEmpty)
        XCTAssertLessThanOrEqual(types.count, SupportedFormats.allExtensions.count)
    }

    func testDurationText() {
        var item = TestSupport.makeItem(name: "clip.mov", kind: .video)
        item.duration = 83
        XCTAssertEqual(item.durationText, "01:23")
        item.duration = 3725
        XCTAssertEqual(item.durationText, "1:02:05")
        item.duration = nil
        XCTAssertNil(item.durationText)
    }
}
