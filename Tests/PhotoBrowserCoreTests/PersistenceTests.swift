import XCTest
@testable import PhotoBrowserCore

final class PersistenceTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var root: URL!

    override func setUpWithError() throws {
        suiteName = "PhotoBrowserTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        root = try TestSupport.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testStoresAndResolvesRecentFolder() throws {
        let store = AppPersistence(defaults: defaults)
        let folder = root.appendingPathComponent("泉州", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        store.store(folder: folder)
        XCTAssertEqual(store.recentFolderName, "泉州")

        let resolved = store.resolvedRecentFolder()
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
    }

    func testFallsBackToPathWhenFolderDisappears() throws {
        let store = AppPersistence(defaults: defaults)
        let folder = root.appendingPathComponent("gone", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store.store(folder: folder)

        try FileManager.default.removeItem(at: folder)
        XCTAssertNil(store.resolvedRecentFolder())
    }

    func testRemembersLastViewedItemAndScrollOffset() {
        let store = AppPersistence(defaults: defaults)
        store.lastViewedItemPath = "/photos/IMG_1234.jpg"
        store.lastScrollOffset = 4288.5

        let reloaded = AppPersistence(defaults: defaults)
        XCTAssertEqual(reloaded.lastViewedItemPath, "/photos/IMG_1234.jpg")
        XCTAssertEqual(reloaded.lastScrollOffset, 4288.5, accuracy: 0.001)
    }

    func testDefaultsForPreferences() {
        let store = AppPersistence(defaults: defaults)
        XCTAssertTrue(store.showVideos)
        XCTAssertEqual(store.sortMode, "fileName")

        store.showVideos = false
        store.sortMode = "captureTime"
        XCTAssertFalse(AppPersistence(defaults: defaults).showVideos)
        XCTAssertEqual(AppPersistence(defaults: defaults).sortMode, "captureTime")
    }
}
