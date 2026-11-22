import Foundation

/// 单个文件的执行结果状态。
public enum OrganizerRunStatus: String, Codable, Sendable {
    /// 成功。
    case ok
    /// 只是预演，没动磁盘。
    case dryRun
    /// 跳过（留在原地）。
    case skipped
    /// 失败。
    case failed
}

/// 单个文件的执行结果。
public struct OrganizerEntryResult: Sendable {
    /// 源文件。
    public let source: URL
    /// 目标文件；跳过时为 nil。
    public let target: URL?
    /// 媒体大类。
    public let kind: OrganizerKind
    /// 照片子类（非照片为 nil）。
    public let variant: OrganizerPhotoVariant?
    /// 拍摄 / 录制时间。
    public let date: Date
    /// 日期来源。
    public let dateSource: OrganizerDateSource
    /// 搬运方式。
    public let action: OrganizerMoveMode
    /// 执行状态。
    public let status: OrganizerRunStatus
    /// 附加说明。
    public let note: String?
    /// 失败原因。
    public let error: String?
    /// 文件大小（字节）。
    public let size: Int64

    public init(
        source: URL,
        target: URL?,
        kind: OrganizerKind,
        variant: OrganizerPhotoVariant? = nil,
        date: Date,
        dateSource: OrganizerDateSource,
        action: OrganizerMoveMode,
        status: OrganizerRunStatus,
        note: String? = nil,
        error: String? = nil,
        size: Int64 = 0
    ) {
        self.source = source
        self.target = target
        self.kind = kind
        self.variant = variant
        self.date = date
        self.dateSource = dateSource
        self.action = action
        self.status = status
        self.note = note
        self.error = error
        self.size = size
    }
}

/// 一次执行的汇总。
public struct OrganizerRunResult: Sendable {
    /// 搬运方式。
    public let mode: OrganizerMoveMode
    /// 是否只是预演。
    public let dryRun: Bool
    /// 归档根目录。
    public let dest: URL
    /// 整理日志路径；预演或写日志失败时为 nil。
    public let reportURL: URL?
    /// 每个文件的结果。
    public let results: [OrganizerEntryResult]

    public init(
        mode: OrganizerMoveMode,
        dryRun: Bool,
        dest: URL,
        reportURL: URL? = nil,
        results: [OrganizerEntryResult] = []
    ) {
        self.mode = mode
        self.dryRun = dryRun
        self.dest = dest
        self.reportURL = reportURL
        self.results = results
    }

    /// 移动成功的文件数。
    public var movedCount: Int {
        results.filter { $0.action == .move && ($0.status == .ok || $0.status == .dryRun) }.count
    }

    /// 复制成功的文件数。
    public var copiedCount: Int {
        results.filter { $0.action == .copy && ($0.status == .ok || $0.status == .dryRun) }.count
    }

    /// 跳过的文件数。
    public var skippedCount: Int {
        results.filter { $0.status == .skipped }.count
    }

    /// 失败的文件数。
    public var failedCount: Int {
        results.filter { $0.status == .failed }.count
    }

    /// 处理掉的总字节数。
    public var totalBytes: Int64 {
        results.filter { $0.status == .ok || $0.status == .dryRun }.reduce(0) { $0 + $1.size }
    }
}

/// 撤销的结果。
public struct OrganizerUndoResult: Sendable {
    /// 读的那份日志。
    public let reportURL: URL
    /// 是否只是预演。
    public let dryRun: Bool
    /// 可以撤销的条目数。
    public let restorable: Int
    /// 实际搬回原位的文件数。
    public let restored: Int
    /// 跳过的条目数。
    public let skipped: Int
    /// 失败的条目数。
    public let failed: Int
    /// 过程中的说明 / 错误。
    public let messages: [String]

    public init(
        reportURL: URL,
        dryRun: Bool,
        restorable: Int,
        restored: Int,
        skipped: Int,
        failed: Int,
        messages: [String] = []
    ) {
        self.reportURL = reportURL
        self.dryRun = dryRun
        self.restorable = restorable
        self.restored = restored
        self.skipped = skipped
        self.failed = failed
        self.messages = messages
    }
}

/// 执行归档计划，并留下可撤销的日志。
public enum OrganizerRunner {

    /// 日志里的工具名。沿用 Python 版的名字，方便老的撤销脚本继续读日志。
    public static let toolName = "camera-organizer"

    /// 日志里的版本号（与 camera-organizer 当前版本一致）。
    public static let toolVersion = "1.1.0"

    /// 按计划搬运文件；`dryRun` 时只返回结果、不碰磁盘。
    ///
    /// - Parameters:
    ///   - plan: 要执行的计划。
    ///   - mode: 移动还是复制。
    ///   - dryRun: 只预演。
    ///   - reportURL: 自定义日志路径；不给就写到 `dest/reportDir/organize-<时间戳>.json`。
    ///   - progress: 进度回调 `(已完成, 总数, 说明)`。搬运是逐个文件来的，
    ///     几百个文件时界面要有个能动的进度条，不然看着像卡住了。
    @discardableResult
    public static func execute(
        plan: OrganizerPlan,
        mode: OrganizerMoveMode = .move,
        dryRun: Bool = false,
        reportURL: URL? = nil,
        progress: ((Int, Int, String) -> Void)? = nil
    ) -> OrganizerRunResult {
        var results: [OrganizerEntryResult] = []
        results.reserveCapacity(plan.entries.count + plan.skipped.count)

        let total = plan.entries.count
        for (index, entry) in plan.entries.enumerated() {
            results.append(runEntry(entry, mode: mode, dryRun: dryRun))
            progress?(index + 1, total, "\(mode.label) \(entry.source.lastPathComponent)")
        }
        for entry in plan.skipped {
            results.append(OrganizerEntryResult(
                source: entry.source,
                target: nil,
                kind: entry.kind,
                variant: entry.variant,
                date: entry.date,
                dateSource: entry.dateSource,
                action: mode,
                status: .skipped,
                note: entry.skipReason,
                error: nil,
                size: entry.size))
        }

        let report = dryRun ? nil : writeReport(plan: plan, mode: mode, results: results, reportURL: reportURL)
        return OrganizerRunResult(
            mode: mode,
            dryRun: dryRun,
            dest: plan.dest,
            reportURL: report,
            results: results)
    }

    /// 按日志把 move 过的文件搬回原位置（copy 模式无法撤销，只能手动删除）。
    public static func undo(reportURL: URL, dryRun: Bool = false) -> OrganizerUndoResult {
        guard let payload = readReport(at: reportURL) else {
            return OrganizerUndoResult(
                reportURL: reportURL,
                dryRun: dryRun,
                restorable: 0,
                restored: 0,
                skipped: 0,
                failed: 0,
                messages: ["找不到或读不懂日志文件：\(reportURL.path)"])
        }

        let rawEntries = payload["entries"] as? [[String: Any]] ?? []
        let moveEntries = rawEntries.filter { ($0["action"] as? String) == "move" }
        let restorable = moveEntries.filter { ($0["status"] as? String) == "ok" }

        var messages: [String] = []
        var restored = 0
        var skipped = 0
        var failed = 0
        let destRoot = (payload["dest"] as? String).map { URL(fileURLWithPath: $0) }

        // 倒序撤销：后搬进去的先搬回来，目录清理才不会互相挡路。
        for item in restorable.reversed() {
            guard let sourcePath = item["source"] as? String,
                  let targetPath = item["target"] as? String else {
                skipped += 1
                messages.append("日志条目缺少路径，跳过。")
                continue
            }
            let source = URL(fileURLWithPath: sourcePath)
            let target = URL(fileURLWithPath: targetPath)

            guard FileManager.default.fileExists(atPath: target.path) else {
                skipped += 1
                messages.append("目标已不存在，跳过：\(targetPath)")
                continue
            }
            guard !FileManager.default.fileExists(atPath: source.path) else {
                skipped += 1
                messages.append("原位置已有同名文件，跳过（不覆盖）：\(sourcePath)")
                continue
            }
            if dryRun {
                restored += 1
                continue
            }
            do {
                try FileManager.default.createDirectory(
                    at: source.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: target, to: source)
                restored += 1
                pruneEmptyParents(from: target.deletingLastPathComponent(), stopAt: destRoot)
            } catch {
                failed += 1
                messages.append("撤销失败 \(targetPath)：\(error.localizedDescription)")
            }
        }

        let copyLeft = rawEntries.filter { ($0["action"] as? String) == "copy" }.count
        if copyLeft > 0 {
            messages.append("本次是复制模式，\(copyLeft) 个文件仍在归档目录里，如需还原请手动删除。")
        }

        return OrganizerUndoResult(
            reportURL: reportURL,
            dryRun: dryRun,
            restorable: restorable.count,
            restored: restored,
            skipped: skipped,
            failed: failed,
            messages: messages)
    }

    // MARK: - 单个文件

    /// 搬一个文件。
    static func runEntry(_ entry: OrganizerPlanEntry, mode: OrganizerMoveMode, dryRun: Bool) -> OrganizerEntryResult {
        func makeResult(
            target: URL?,
            action: OrganizerMoveMode,
            status: OrganizerRunStatus,
            note: String?,
            error: String? = nil
        ) -> OrganizerEntryResult {
            OrganizerEntryResult(
                source: entry.source,
                target: target,
                kind: entry.kind,
                variant: entry.variant,
                date: entry.date,
                dateSource: entry.dateSource,
                action: action,
                status: status,
                note: note,
                error: error,
                size: entry.size)
        }

        guard let target = entry.target else {
            return makeResult(target: nil, action: mode, status: .skipped, note: entry.skipReason)
        }
        if dryRun {
            return makeResult(target: target, action: mode, status: .dryRun, note: entry.note)
        }

        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            if mode == .move {
                try FileManager.default.moveItem(at: entry.source, to: target)
            } else {
                try FileManager.default.copyItem(at: entry.source, to: target)
            }
            return makeResult(target: target, action: mode, status: .ok, note: entry.note)
        } catch {
            return makeResult(
                target: target,
                action: mode,
                status: .failed,
                note: entry.note,
                error: "\(error.localizedDescription)")
        }
    }

    // MARK: - 日志

    /// 默认日志路径：`dest/reportDir/organize-<时间戳>.json`。
    static func defaultReportURL(plan: OrganizerPlan) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        return plan.dest
            .appendingPathComponent(plan.options.reportDir, isDirectory: true)
            .appendingPathComponent("organize-\(stamp).json")
    }

    /// 写 JSON 日志。字段和 Python 版 `_write_report` 保持一致，老的撤销脚本还能读。
    static func writeReport(
        plan: OrganizerPlan,
        mode: OrganizerMoveMode,
        results: [OrganizerEntryResult],
        reportURL: URL?
    ) -> URL? {
        let target = reportURL ?? defaultReportURL(plan: plan)
        let stats: [String: Any] = [
            "moved": results.filter { $0.action == .move && ($0.status == .ok || $0.status == .dryRun) }.count,
            "copied": results.filter { $0.action == .copy && ($0.status == .ok || $0.status == .dryRun) }.count,
            "skipped": results.filter { $0.status == .skipped }.count,
            "failed": results.filter { $0.status == .failed }.count,
            "bytes": results.filter { $0.status == .ok || $0.status == .dryRun }.reduce(0) { $0 + $1.size }
        ]
        let entryPayloads: [[String: Any]] = results.map { entry in
            [
                "source": entry.source.path,
                "target": entry.target?.path ?? NSNull(),
                "kind": entry.kind.rawValue,
                "date": dateOnly(entry.date),
                "date_source": entry.dateSource.rawValue,
                "action": entry.status == .skipped ? "skip" : entry.action.rawValue,
                "status": entry.status == .dryRun ? "dry-run" : entry.status.rawValue,
                "note": entry.note ?? NSNull(),
                "error": entry.error ?? NSNull(),
                "size": entry.size,
                "variant": entry.variant?.rawValue ?? NSNull()
            ]
        }
        let payload: [String: Any] = [
            "tool": toolName,
            "version": toolVersion,
            "created_at": localTimestamp(),
            "mode": mode.rawValue,
            "dest": plan.dest.path,
            "sources": plan.sources.map(\.path),
            "layout": plan.options.layout.rawValue,
            "split": plan.options.split,
            "split_photos": plan.options.splitPhotos,
            "stats": stats,
            "entries": entryPayloads,
            "errors": plan.errors
        ]

        do {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let data = try JSONSerialization.data(
                withJSONObject: payload,
                options: [.prettyPrinted, .withoutEscapingSlashes])
            try data.write(to: target)
            return target
        } catch {
            return nil
        }
    }

    /// 读 JSON 日志。
    static func readReport(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let payload = object as? [String: Any] else {
            return nil
        }
        return payload
    }

    // MARK: - 工具

    /// 搬走文件后顺手删掉空目录（只删空目录，且不越过归档根目录）。
    static func pruneEmptyParents(from start: URL, stopAt: URL?) {
        let stop = stopAt?.resolvingSymlinksInPath().standardizedFileURL.path
        var current = start
        while true {
            let resolved = current.resolvingSymlinksInPath().standardizedFileURL.path
            if resolved == stop { return }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: current.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return }
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: current.path),
               !contents.isEmpty {
                return
            }
            do {
                try FileManager.default.removeItem(at: current)
            } catch {
                return
            }
            current = current.deletingLastPathComponent()
        }
    }

    /// 本机时区下的时间戳（`2023-09-15T10:11:12`）。
    static func localTimestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    /// 日期部分（`2023-09-15`），和 Python 版 `date.isoformat()` 一致。
    static func dateOnly(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
