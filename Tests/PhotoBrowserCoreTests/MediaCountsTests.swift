import XCTest
@testable import PhotoBrowserCore

final class MediaCountsTests: XCTestCase {

    func testRemoveUndoesAdd() {
        var counts = MediaCounts()
        counts.add(.photo)
        counts.add(.photo)
        counts.add(.raw)
        counts.add(.video)

        counts.remove(.photo)
        counts.remove(.raw)

        XCTAssertEqual(counts.photo, 1)
        XCTAssertEqual(counts.raw, 0)
        XCTAssertEqual(counts.video, 1)
        XCTAssertEqual(counts.stillCount, 1)
    }

    func testRemoveNeverGoesNegative() {
        var counts = MediaCounts()
        counts.remove(.photo)
        counts.remove(.raw)
        counts.remove(.video)
        XCTAssertEqual(counts.total, 0)
    }
}
