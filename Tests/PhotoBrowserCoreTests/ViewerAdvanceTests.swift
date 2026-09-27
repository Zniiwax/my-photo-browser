import XCTest
@testable import PhotoBrowserCore

final class ViewerAdvanceTests: XCTestCase {

    private let items = ["a", "b", "c", "d"].map {
        MediaItem(url: URL(fileURLWithPath: "/tmp/\($0).jpg"), kind: .photo)
    }

    func testMovesToNextItem() {
        XCTAssertEqual(ViewerAdvance.survivor(after: "/tmp/b.jpg", removing: ["/tmp/b.jpg"], in: items), "/tmp/c.jpg")
    }

    func testSkipsTheWholeDeletedBatch() {
        // 成对删除（RAW + JPEG）时，连续几张会一起消失。
        let removed: Set<String> = ["/tmp/b.jpg", "/tmp/c.jpg"]
        XCTAssertEqual(ViewerAdvance.survivor(after: "/tmp/b.jpg", removing: removed, in: items), "/tmp/d.jpg")
    }

    func testFallsBackToPreviousItemAtTheEnd() {
        XCTAssertEqual(ViewerAdvance.survivor(after: "/tmp/d.jpg", removing: ["/tmp/d.jpg"], in: items), "/tmp/c.jpg")
    }

    func testReturnsNilWhenEverythingIsGone() {
        let all = Set(items.map(\.id))
        XCTAssertNil(ViewerAdvance.survivor(after: "/tmp/b.jpg", removing: all, in: items))
    }

    func testKeepsCurrentItemWhenItIsNotDeleted() {
        XCTAssertEqual(ViewerAdvance.survivor(after: "/tmp/b.jpg", removing: ["/tmp/a.jpg"], in: items), "/tmp/b.jpg")
    }

    func testHandlesUnknownCurrentItem() {
        XCTAssertNil(ViewerAdvance.survivor(after: "/tmp/gone.jpg", removing: [], in: items))
    }

    func testSingleItemList() {
        let single = [MediaItem(url: URL(fileURLWithPath: "/tmp/only.jpg"), kind: .photo)]
        XCTAssertNil(ViewerAdvance.survivor(after: "/tmp/only.jpg", removing: ["/tmp/only.jpg"], in: single))
    }
}
