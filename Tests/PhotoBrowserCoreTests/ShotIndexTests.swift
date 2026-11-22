import XCTest
@testable import PhotoBrowserCore

/// 拍摄单元（同一张照片的多个格式）与连拍判重的交互。
///
/// 这一组测试是为了钉住一个真实踩到的坑：
/// 「同一张照片的 RAW + 压缩 RAW」时间完全相同、画面一模一样，
/// 在「文件之间」判重时会被当成连拍重复 —— 于是 RAW 全被标成「淘汰」。
final class ShotIndexTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func item(
        _ path: String,
        seconds: TimeInterval,
        kind: MediaKind = .photo
    ) -> MediaItem {
        MediaItem(
            url: URL(fileURLWithPath: path),
            kind: kind,
            fileSize: 1024,
            captureDate: base.addingTimeInterval(seconds))
    }

    // MARK: - 归组

    func testSameDirectorySameStemIsOneShot() {
        let raw = item("/lib/DSC1.ARW", seconds: 0, kind: .raw)
        let jpeg = item("/lib/DSC1.JPG", seconds: 0)
        let index = ShotIndex(items: [raw, jpeg])

        XCTAssertEqual(index.shots.count, 1)
        XCTAssertEqual(index.shots[0].members.count, 2)
    }

    func testSiblingDirectoriesSameStemIsOneShot() {
        // 索尼的存法：HIF/ 与 RAW/ 各一份。
        let hif = item("/lib/HIF/DSC1.HIF", seconds: 0)
        let raw = item("/lib/RAW/DSC1.ARW", seconds: 0, kind: .raw)
        let index = ShotIndex(items: [hif, raw])

        XCTAssertEqual(index.shots.count, 1, "HIF 与 RAW 是同一张")
    }

    func testDifferentStemsAreDifferentShots() {
        let a = item("/lib/DSC1.JPG", seconds: 0)
        let b = item("/lib/DSC2.JPG", seconds: 1)
        let index = ShotIndex(items: [a, b])
        XCTAssertEqual(index.shots.count, 2)
    }

    func testUnrelatedFoldersAreNotOneShot() {
        // 父目录都不一样 —— 不能因为同名就归一组。
        let a = item("/lib/one/DSC1.ARW", seconds: 0, kind: .raw)
        let b = item("/other/DSC1.JPG", seconds: 0)
        let index = ShotIndex(items: [a, b])
        XCTAssertEqual(index.shots.count, 2)
    }

    func testVideosAreIgnored() {
        let video = item("/lib/VID1.MOV", seconds: 0, kind: .video)
        let index = ShotIndex(items: [video])
        XCTAssertTrue(index.shots.isEmpty)
    }

    // MARK: - 判重

    func testSameShotInTwoFormatsIsNotTreatedAsBurst() {
        // 这就是用户遇到的那个坑：RAW + HIF，时间相同、画面一样。
        // 折叠成一个单元之后，它们之间不再比较 —— 不该成组。
        let hif = item("/lib/HIF/DSC1.HIF", seconds: 0)
        let raw = item("/lib/RAW/DSC1.ARW", seconds: 0, kind: .raw)
        let features: [String: [Float]] = [
            "/lib/HIF/DSC1.HIF": [0, 0],
            "/lib/RAW/DSC1.ARW": [0, 0.02],
        ]

        let groups = BurstDetector.groups(among: [hif, raw], features: features)
        XCTAssertTrue(groups.isEmpty, "同一张的两个格式不算「连拍重复」")
    }

    func testRealBurstWithPairedFormatsIsStillDetected() {
        // 真正连拍 3 下，每一下都存了 RAW + JPEG（同一个目录）。
        // 折叠成 3 个单元后仍然是 1 组，而且被标掉的是**整个单元**（两个格式都标）。
        var items: [MediaItem] = []
        var features: [String: [Float]] = [:]
        for index in 0..<3 {
            let seconds = TimeInterval(index * 2)
            let raw = item("/lib/DSC\(index).ARW", seconds: seconds, kind: .raw)
            let jpeg = item("/lib/DSC\(index).JPG", seconds: seconds)
            items += [raw, jpeg]
            features["/lib/DSC\(index).ARW"] = [0, 0.01 * Float(index)]
            features["/lib/DSC\(index).JPG"] = [0, 0.01 * Float(index)]
        }

        let groups = BurstDetector.groups(among: items, features: features)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].shots.count, 3, "3 个拍摄单元")
        XCTAssertEqual(groups[0].items.count, 6, "每个单元两个文件")
        XCTAssertEqual(groups[0].others.count, 4, "留下 1 个单元（2 个文件），标掉另外 2 个单元（4 个文件）")
    }

    func testKeeperShotKeepsAllItsFormats() {
        // 三张连拍，每张两个格式；中间那张评分最高 —— 留下的是**那一张的两个格式**。
        var items: [MediaItem] = []
        var features: [String: [Float]] = [:]
        for index in 0..<3 {
            let seconds = TimeInterval(index * 2)
            let raw = item("/lib/DSC\(index).ARW", seconds: seconds, kind: .raw)
            let jpeg = item("/lib/DSC\(index).JPG", seconds: seconds)
            items += [raw, jpeg]
            features["/lib/DSC\(index).ARW"] = [0, 0.01 * Float(index)]
            features["/lib/DSC\(index).JPG"] = [0, 0.01 * Float(index)]
        }

        let groups = BurstDetector.groups(
            among: items, features: features, ratings: ["/lib/DSC1.JPG": 5])
        XCTAssertEqual(groups.count, 1)
        let keeperNames = Set(groups[0].keeperShot.members.map(\.fileName))
        XCTAssertEqual(keeperNames, ["DSC1.ARW", "DSC1.JPG"], "评分高的那一「张」两个格式都留下")
        XCTAssertEqual(groups[0].others.count, 4)
    }

    func testSameShotWithDifferentRatingsIsStillNotAGroup() {
        let raw = item("/lib/DSC1.ARW", seconds: 0, kind: .raw)
        let jpeg = item("/lib/DSC1.JPG", seconds: 0)
        let features: [String: [Float]] = [
            "/lib/DSC1.ARW": [0, 0],
            "/lib/DSC1.JPG": [0, 0.01],
        ]

        let groups = BurstDetector.groups(
            among: [raw, jpeg], features: features, ratings: ["/lib/DSC1.ARW": 3])
        XCTAssertTrue(groups.isEmpty, "同一张的两个格式仍然不该成组")
    }

    func testGenuineBurstIsStillDetectedWithoutFormats() {
        // 行为没变：单纯的三张连拍照样能认出来。
        let items = [
            item("/lib/a.jpg", seconds: 0),
            item("/lib/b.jpg", seconds: 2),
            item("/lib/c.jpg", seconds: 4),
        ]
        let features: [String: [Float]] = [
            "/lib/a.jpg": [0, 0],
            "/lib/b.jpg": [0, 0.1],
            "/lib/c.jpg": [0, 0.15],
        ]
        let groups = BurstDetector.groups(among: items, features: features)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].others.count, 2)
    }
}
