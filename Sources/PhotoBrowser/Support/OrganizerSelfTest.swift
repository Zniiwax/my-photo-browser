import Foundation
import PhotoBrowserCore

/// 无界面自检：`PhotoBrowser --selftest-organizer <文件夹> [目标文件夹]`
///
/// 在真实素材上验证两件最容易出错、又最不敢出错的事：
///
/// 1. **孤儿 RAW 的判定** —— HIF 与 RAW 对不上的那些文件；
///    以及**同组文件**能不能跨目录配对出来。
/// 2. **整理规划** —— 目标目录结构对不对（照片/视频 → 日期 → 类型），
///    只算计划、**不动任何文件**。
///
/// 这个自检只读磁盘，可以放心对着真素材跑。
enum OrganizerSelfTest {

    /// - Parameter execute: 传 "execute" 时会真的搬文件（然后立刻撤销）——
    ///   只应该对着**副本**跑，别对着原素材跑。
    static func run(folderPath: String, destinationPath: String?, execute: Bool = false) {
        let source = URL(fileURLWithPath: folderPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: source.path) else {
            print("找不到文件夹：\(source.path)")
            exit(64)
        }

        print("=== 素材：\(source.path) ===")

        // MARK: - 扫描

        let scanner = MediaScanner(includeVideos: true, batchSize: 256)
        var items: [MediaItem] = []
        var folders: [String] = []
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            for await event in scanner.scan(folder: source) {
                switch event {
                case .batch(let batch): items.append(contentsOf: batch)
                case .folders(let paths): folders.append(contentsOf: paths)
                default: break
                }
            }
            semaphore.signal()
        }
        semaphore.wait()

        print("素材 \(items.count) 个 · 目录 \(folders.count) 个")

        // MARK: - 同组文件 / 孤儿 RAW

        let index = CompanionIndex(items: items, directories: folders)
        print("--- 同组文件 ---")
        print("孤儿 RAW：\(index.orphanRaws.count) 个")
        for item in index.orphanRaws.prefix(20) {
            print("  · \(item.fileName)  （\(MediaFormat.bytes(item.fileSize))）")
        }
        print("孤儿压缩 RAW：\(index.orphanCompressedRaws.count) 个")
        for item in index.orphanCompressedRaws.prefix(20) {
            print("  · \(item.fileName)")
        }

        // 抽样看看「同组文件」能不能配出来。
        var paired = 0
        for item in items where item.kind == .raw {
            if !index.companions(of: item).isEmpty {
                paired += 1
            }
        }
        print("能配出同组文件的 RAW：\(paired) 个")

        // MARK: - 整理规划

        let destination = destinationPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? source.appendingPathComponent("整理结果", isDirectory: true)
        print("--- 整理规划（只读，不动文件）---")
        print("目标根：\(destination.path)")

        let options = OrganizerOptions(dest: destination)
        let plan = OrganizerPlanner.plan(sources: [source], options: options)

        print("待整理 \(plan.entries.count) 个 · 跳过 \(plan.skipped.count) 个 · 共 \(MediaFormat.bytes(plan.totalSize))")
        print("按类型：" + OrganizerPhotoVariant.allCases
            .compactMap { variant in
                guard let count = plan.countsByVariant[variant], count > 0 else { return nil }
                return "\(variant.label) \(count)"
            }
            .joined(separator: " · "))
        print("按大类：" + OrganizerKind.allCases
            .compactMap { kind in
                guard let count = plan.countsByKind[kind], count > 0 else { return nil }
                return "\(kind.label) \(count)"
            }
            .joined(separator: " · "))

        // 日期是从哪儿来的？EXIF 读不到就退到文件名、再退到文件时间 ——
        // 想知道到底走了哪条路，才好判断结果靠不靠谱。
        var sources: [OrganizerDateSource: Int] = [:]
        for entry in plan.entries { sources[entry.dateSource, default: 0] += 1 }
        print("日期来源：" + OrganizerDateSource.allCases
            .compactMap { source in
                guard let count = sources[source], count > 0 else { return nil }
                return "\(source.label) \(count)"
            }
            .joined(separator: " · "))

        // 按目标目录归个组，一眼就能看出结构对不对。
        var byDirectory: [String: Int] = [:]
        for entry in plan.entries {
            guard let target = entry.target else { continue }
            let directory = target.deletingLastPathComponent().path
            let base = destination.standardizedFileURL.path
            let relative = directory.hasPrefix(base)
                ? String(directory.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : directory
            byDirectory[relative, default: 0] += 1
        }
        print("--- 目标目录 ---")
        for directory in byDirectory.keys.sorted() {
            print("  \(directory)：\(byDirectory[directory] ?? 0) 个")
        }

        if !plan.skipped.isEmpty {
            print("--- 跳过的（前 10 个）---")
            for entry in plan.skipped.prefix(10) {
                print("  · \(entry.source.lastPathComponent)：\(entry.skipReason ?? "")")
            }
        }
        if !plan.errors.isEmpty {
            print("--- 错误 ---")
            for error in plan.errors { print("  · \(error)") }
        }

        // MARK: - 真的执行一遍，再撤销（只该对着副本跑）

        if execute {
            print("--- 执行 ---")
            let result = OrganizerRunner.execute(plan: plan, mode: .move)
            print("搬走 \(result.movedCount) 个 · 跳过 \(result.skippedCount) 个 · 失败 \(result.failedCount) 个 · 共 \(MediaFormat.bytes(result.totalBytes))")
            if let report = result.reportURL {
                print("日志：\(report.path)")
            }
            // 抽查一个文件是不是真的到了目标目录。
            if let first = plan.entries.first, let target = first.target {
                print("抽查：\(first.source.lastPathComponent) → \(target.lastPathComponent)"
                    + "（目标存在：\(FileManager.default.fileExists(atPath: target.path))）")
            }
            print("--- 撤销 ---")
            if let report = result.reportURL {
                let undo = OrganizerRunner.undo(reportURL: report)
                print("搬回 \(undo.restored) 个 · 跳过 \(undo.skipped) 个 · 失败 \(undo.failed) 个")
                for message in undo.messages.prefix(5) { print("  · \(message)") }
            }
            // 撤销之后，源目录里的文件应该都回来了（要递归数，文件回到原来的子目录里）。
            var restoredCount = 0
            var restoredBytes: Int64 = 0
            if let walker = FileManager.default.enumerator(
                at: source,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]) {
                for case let url as URL in walker {
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values?.isRegularFile == true else { continue }
                    restoredCount += 1
                    restoredBytes += Int64(values?.fileSize ?? 0)
                }
            }
            let originalBytes = items.reduce(Int64(0)) { $0 + $1.fileSize }
            print("撤销后源目录还有 \(restoredCount) 个文件（原来 \(items.count) 个），"
                + "共 \(MediaFormat.bytes(restoredBytes))（原来 \(MediaFormat.bytes(originalBytes))）")
        }

        print("=== 自检结束（没有修改任何文件）===")
        exit(0)
    }
}
