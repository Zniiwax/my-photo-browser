import XCTest
@testable import PhotoBrowserCore

final class OrganizerTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserOrganizerTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    // MARK: - 工具

    /// 写一个非空文件（内容随便，反正解析不出 EXIF，靠文件名取日期）。
    @discardableResult
    private func writeFile(_ relativePath: String, bytes: Int = 16) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        let data = Data(repeating: 0x41, count: max(bytes, 0))
        try data.write(to: url)
        return url
    }

    /// 目标文件**所在目录**相对归档根的名字（方便断言层级）。
    private func relativeDirectory(of target: URL?, under dest: URL) -> String? {
        guard let target else { return nil }
        let base = dest.standardizedFileURL.path
        let path = target.deletingLastPathComponent().standardizedFileURL.path
        guard path.hasPrefix(base) else { return nil }
        return String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func components(of date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    // MARK: - 照片子类

    func testPhotoVariantClassification() {
        XCTAssertEqual(variant("IMG_0001.HIF"), .hif)
        XCTAssertEqual(variant("DSC00001.ARW"), .raw)
        XCTAssertEqual(variant("IMG_1234.HEIC"), .iphone)
        XCTAssertEqual(variant("IMG_E1234.HEIC"), .iphone)
        XCTAssertEqual(variant("IMG_20230915_101112.HEIC"), .iphone)
        XCTAssertEqual(variant("DSC00001.JPG"), .other)
        XCTAssertEqual(variant("IMG_1234 (1).HEIC"), .iphone, "去掉重复后缀后仍是 iPhone 命名")
    }

    func testAppleMakeIsDetected() {
        XCTAssertTrue(OrganizerClassifier.isAppleMake("Apple"))
        XCTAssertTrue(OrganizerClassifier.isAppleMake(" apple "))
        XCTAssertTrue(OrganizerClassifier.isAppleMake("Apple\u{0}"))
        XCTAssertFalse(OrganizerClassifier.isAppleMake("SONY"))
        XCTAssertFalse(OrganizerClassifier.isAppleMake(nil))
    }

    func testPairKeyNormalizesEditedAndDuplicateNames() {
        XCTAssertEqual(OrganizerClassifier.pairKey(for: url("IMG_1234 (1).HEIC")), "IMG_1234")
        XCTAssertEqual(OrganizerClassifier.pairKey(for: url("IMG_E1234.HEIC")), "IMG_1234")
        XCTAssertEqual(OrganizerClassifier.pairKey(for: url("IMG_1234.HEIC")), "IMG_1234")
    }

    private func variant(_ name: String) -> OrganizerPhotoVariant {
        OrganizerClassifier.photoVariant(for: url(name))
    }

    private func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name)")
    }

    // MARK: - 文件名日期

    func testFilenameDateParsing() {
        let parsed = OrganizerDateResolver.filenameDate(of: "IMG_20230915_101112.HEIC")
        let parts = parsed.map { components(of: $0) }
        XCTAssertEqual(parts?.year, 2023)
        XCTAssertEqual(parts?.month, 9)
        XCTAssertEqual(parts?.day, 15)
        XCTAssertEqual(parts?.hour, 10)
        XCTAssertEqual(parts?.minute, 11)
        XCTAssertEqual(parts?.second, 12)

        let second = OrganizerDateResolver.filenameDate(of: "PXL_20230101_000000.JPG").map { components(of: $0) }
        XCTAssertEqual(second?.year, 2023)
        XCTAssertEqual(second?.month, 1)
        XCTAssertEqual(second?.day, 1)
        XCTAssertEqual(second?.hour, 0)

        XCTAssertNil(OrganizerDateResolver.filenameDate(of: "DSC00001.JPG"), "文件名里没有日期")
    }

    // MARK: - TIFF EXIF 解析

    func testParsesHandBuiltLittleEndianTIFF() throws {
        let data = try makeTIFF(
            make: "SONY",
            model: "ILCE-7M4",
            dateTime: "2020:01:02 03:04:05",
            dateTimeOriginal: "2023:09:15 10:11:12",
            littleEndian: true)

        let info = OrganizerEXIFReader.parseTIFF(data)
        XCTAssertEqual(info.make, "SONY")
        XCTAssertEqual(info.model, "ILCE-7M4")

        let original = try XCTUnwrap(info.dateTimeOriginal)
        let parts = components(of: original)
        XCTAssertEqual(parts.year, 2023)
        XCTAssertEqual(parts.month, 9)
        XCTAssertEqual(parts.day, 15)
        XCTAssertEqual(parts.hour, 10)
        XCTAssertEqual(parts.minute, 11)
        XCTAssertEqual(parts.second, 12)

        // 拍摄时间优先于文件修改时间。
        XCTAssertEqual(info.resolvedDate, original)

        let modified = try XCTUnwrap(info.dateTime)
        XCTAssertEqual(components(of: modified).year, 2020)
    }

    func testParsesHandBuiltBigEndianTIFF() throws {
        let data = try makeTIFF(
            make: "SONY",
            model: "ILCE-7M4",
            dateTime: "2020:01:02 03:04:05",
            dateTimeOriginal: "2023:09:15 10:11:12",
            littleEndian: false)

        let info = OrganizerEXIFReader.parseTIFF(data)
        XCTAssertEqual(info.make, "SONY")
        let original = try XCTUnwrap(info.dateTimeOriginal)
        XCTAssertEqual(components(of: original).year, 2023)
        XCTAssertEqual(components(of: original).day, 15)
    }

    func testRejectsGarbageTIFF() {
        let info = OrganizerEXIFReader.parseTIFF(Data("not a tiff at all".utf8))
        XCTAssertNil(info.make)
        XCTAssertNil(info.dateTimeOriginal)
    }

    /// 手工拼一个最小 TIFF：IFD0（Make / Model / DateTime / Exif 指针）+ Exif 子 IFD（DateTimeOriginal）。
    private func makeTIFF(
        make: String,
        model: String,
        dateTime: String,
        dateTimeOriginal: String,
        littleEndian: Bool
    ) throws -> Data {
        let makeBytes = Array(make.utf8) + [0]
        let modelBytes = Array(model.utf8) + [0]
        let dateTimeBytes = Array(dateTime.utf8) + [0]
        let originalBytes = Array(dateTimeOriginal.utf8) + [0]

        func u16(_ value: UInt16) -> [UInt8] {
            littleEndian
                ? [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
                : [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        func u32(_ value: UInt32) -> [UInt8] {
            littleEndian
                ? [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
                : [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
        }
        func entry(tag: UInt16, type: UInt16, count: UInt32, offset: UInt32) -> [UInt8] {
            u16(tag) + u16(type) + u32(count) + u32(offset)
        }

        let ifd0Offset: UInt32 = 8
        let ifd0Size = 2 + 4 * 12
        let exifOffset = ifd0Offset + UInt32(ifd0Size)
        let exifSize = 2 + 1 * 12
        let dataOffset = exifOffset + UInt32(exifSize)

        let makeOffset = dataOffset
        let modelOffset = makeOffset + UInt32(makeBytes.count)
        let dateTimeOffset = modelOffset + UInt32(modelBytes.count)
        let originalOffset = dateTimeOffset + UInt32(dateTimeBytes.count)

        var bytes: [UInt8] = []
        bytes += littleEndian ? [0x49, 0x49] : [0x4D, 0x4D]   // "II" / "MM"
        bytes += u16(42)
        bytes += u32(ifd0Offset)

        bytes += u16(4)
        bytes += entry(tag: 0x010F, type: 2, count: UInt32(makeBytes.count), offset: makeOffset)
        bytes += entry(tag: 0x0110, type: 2, count: UInt32(modelBytes.count), offset: modelOffset)
        bytes += entry(tag: 0x0132, type: 2, count: UInt32(dateTimeBytes.count), offset: dateTimeOffset)
        bytes += entry(tag: 0x8769, type: 4, count: 1, offset: exifOffset)

        bytes += u16(1)
        bytes += entry(tag: 0x9003, type: 2, count: UInt32(originalBytes.count), offset: originalOffset)

        bytes += makeBytes
        bytes += modelBytes
        bytes += dateTimeBytes
        bytes += originalBytes

        return Data(bytes)
    }

    // MARK: - 规划

    func testPlanDirectoryLayout() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)

        // 文件名里带日期 —— 这样日期是确定的（不依赖文件系统时间）。
        try writeFile("source/DSC_20230915.JPG")              // 2023-09-15，只有一种子类
        try writeFile("source/IMG_20230916_101112.HEIC")      // 2023-09-16，iPhone
        try writeFile("source/DSC_20230916.ARW")              // 2023-09-16，RAW → 当天出现两种子类
        try writeFile("source/VID_20230917.MOV")              // 视频
        try writeFile("source/a/IMG_20230918_101112.HEIC")    // 同名冲突
        try writeFile("source/b/IMG_20230918_101112.HEIC")

        let options = OrganizerOptions(dest: dest)
        let plan = OrganizerPlanner.plan(sources: [source], options: options)

        // 单一种类的一天：没有子类目录层。
        let single = try XCTUnwrap(plan.entries.first { $0.source.lastPathComponent == "DSC_20230915.JPG" })
        XCTAssertEqual(relativeDirectory(of: single.target, under: dest), "照片/2023-09-15")

        // 两种子类的一天：两个文件各自进自己的子类目录。
        let iphone = try XCTUnwrap(plan.entries.first { $0.source.lastPathComponent == "IMG_20230916_101112.HEIC" })
        let raw = try XCTUnwrap(plan.entries.first { $0.source.lastPathComponent == "DSC_20230916.ARW" })
        XCTAssertEqual(relativeDirectory(of: iphone.target, under: dest), "照片/2023-09-16/iPhone")
        XCTAssertEqual(relativeDirectory(of: raw.target, under: dest), "照片/2023-09-16/RAW")

        // 视频进「视频」目录，且不细分。
        let video = try XCTUnwrap(plan.entries.first { $0.source.lastPathComponent == "VID_20230917.MOV" })
        XCTAssertEqual(relativeDirectory(of: video.target, under: dest), "视频/2023-09-17")

        // 同名冲突：第二个自动改名成 _1。
        let conflicting = plan.entries.filter { $0.source.lastPathComponent == "IMG_20230918_101112.HEIC" }
        XCTAssertEqual(conflicting.count, 2)
        let names = Set(conflicting.compactMap { $0.target?.lastPathComponent })
        XCTAssertEqual(names, ["IMG_20230918_101112.HEIC", "IMG_20230918_101112_1.HEIC"])
        XCTAssertTrue(conflicting.contains { $0.conflict == .renamed })

        XCTAssertEqual(plan.countsByKind[.photo], 5)
        XCTAssertEqual(plan.countsByKind[.video], 1)
        XCTAssertEqual(plan.countsByVariant[.iphone], 3)
        XCTAssertEqual(plan.countsByVariant[.raw], 1)
        XCTAssertEqual(plan.countsByVariant[.other], 1)
    }

    func testPlanIgnoresLayoutExportProducts() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)

        try writeFile("source/DSC_20230915.JPG")
        try writeFile("source/2026-09-27 143022 横竖混拼.png")
        try writeFile("source/2026-09-27 143022 色块 + 单图.jpg")
        let nested = source.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try writeFile("source/sub/2026-09-27 143023 散落拼贴.jpg")

        let options = OrganizerOptions(dest: dest)
        let plan = OrganizerPlanner.plan(sources: [source], options: options)

        XCTAssertEqual(plan.entries.map(\.source.lastPathComponent), ["DSC_20230915.JPG"])
    }

    func testPlanSkipsEmptyFileWithReason() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try writeFile("source/EMPTY_20230919.HEIC", bytes: 0)

        let plan = OrganizerPlanner.plan(sources: [source], options: OrganizerOptions(dest: dest))

        XCTAssertTrue(plan.entries.isEmpty)
        XCTAssertEqual(plan.skipped.count, 1)
        let skipped = try XCTUnwrap(plan.skipped.first)
        XCTAssertEqual(skipped.status, .skipped)
        XCTAssertTrue(skipped.skipReason?.contains("文件为空") == true, "跳过原因要写明是空文件")
    }

    func testPlanSkipsFilesWithoutSource() throws {
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        let plan = OrganizerPlanner.plan(
            sources: [root.appendingPathComponent("nope")],
            options: OrganizerOptions(dest: dest))
        XCTAssertTrue(plan.entries.isEmpty)
        XCTAssertEqual(plan.errors.count, 1)
    }

    // MARK: - 执行与撤销

    func testExecuteWritesReportAndUndoRestoresFile() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = try writeFile("source/MOV_20230920.JPG")

        let plan = OrganizerPlanner.plan(sources: [source], options: OrganizerOptions(dest: dest))
        XCTAssertEqual(plan.entries.count, 1)

        // 预演不动磁盘。
        let dry = OrganizerRunner.execute(plan: plan, mode: .move, dryRun: true)
        XCTAssertEqual(dry.movedCount, 1)
        XCTAssertNil(dry.reportURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(dry.results.first?.status == .dryRun)

        // 真搬。
        let result = OrganizerRunner.execute(plan: plan, mode: .move)
        XCTAssertEqual(result.movedCount, 1)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertGreaterThan(result.totalBytes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "源文件应该被搬走了")

        let moved = try XCTUnwrap(result.results.first)
        let target = try XCTUnwrap(moved.target)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(relativeDirectory(of: target, under: dest), "照片/2023-09-20")

        // 日志写出来了，字段和 Python 版一致。
        let report = try XCTUnwrap(result.reportURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.path))
        let payload = try XCTUnwrap(OrganizerRunner.readReport(at: report))
        XCTAssertEqual(payload["tool"] as? String, "camera-organizer")
        XCTAssertEqual(payload["mode"] as? String, "move")
        let entries = try XCTUnwrap(payload["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?["action"] as? String, "move")
        XCTAssertEqual(entries.first?["status"] as? String, "ok")
        XCTAssertEqual(entries.first?["kind"] as? String, "photo")

        // 撤销：文件回到原位。
        let undo = OrganizerRunner.undo(reportURL: report)
        XCTAssertEqual(undo.restorable, 1)
        XCTAssertEqual(undo.restored, 1)
        XCTAssertEqual(undo.failed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "撤销后文件应该回到原位")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testUndoDoesNotOverwriteExistingSource() throws {
        let source = root.appendingPathComponent("source", isDirectory: true)
        let dest = root.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let file = try writeFile("source/MOV_20230921.JPG")

        let plan = OrganizerPlanner.plan(sources: [source], options: OrganizerOptions(dest: dest))
        let result = OrganizerRunner.execute(plan: plan, mode: .move)
        let report = try XCTUnwrap(result.reportURL)

        // 原位置又有了一个同名文件：撤销必须跳过，不能覆盖。
        try writeFile("source/MOV_20230921.JPG", bytes: 4)
        let undo = OrganizerRunner.undo(reportURL: report)
        XCTAssertEqual(undo.restored, 0)
        XCTAssertEqual(undo.skipped, 1)
        XCTAssertTrue(undo.messages.contains { $0.contains("不覆盖") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}
