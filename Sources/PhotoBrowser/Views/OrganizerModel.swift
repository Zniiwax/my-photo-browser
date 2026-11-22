import SwiftUI
import PhotoBrowserCore

/// 「整理文件夹」面板的打开请求。
///
/// 用 `.sheet(item:)` 挂载，和排版 / AI 两个面板一个套路：请求本身带 id，
/// 面板关掉时把它置空即可，不用额外维护一个 Bool。
struct OrganizerRequest: Identifiable {
    let id = UUID()
    /// 打开时默认选中的源文件夹（一般是工作区的第一个根）。
    var suggestedSource: URL?
}

/// 「整理文件夹」面板的状态。
///
/// 流程是「选源 → 选目标 → 预览 → 确认 → 执行 → 可撤销」：
/// 计划阶段只读磁盘，所以预览和真正执行走的是同一套逻辑，
/// 用户在预览里看到的目标路径就是文件最终会去的地方。
@MainActor
final class OrganizerModel: ObservableObject {

    // MARK: - 输入

    /// 源文件夹：那一堆还没分类的文件。
    @Published var source: URL?
    /// 目标文件夹：分类结果放哪。
    @Published var destination: URL?
    /// 日期怎么分层。
    @Published var layout: OrganizerLayout = .day
    /// 照片 / 视频分开。
    @Published var splitMedia = true
    /// 照片再分 HIF / RAW / iPhone / 普通照片（同一天只有一种时不加这层）。
    @Published var splitPhotos = true
    /// 其它文件（不是照片也不是视频）也一并归档。
    @Published var includeOthers = false
    /// 移动（默认）还是复制。
    @Published var moveMode: OrganizerMoveMode = .move
    /// 同名冲突怎么办。
    @Published var conflictPolicy: OrganizerConflictPolicy = .rename

    // MARK: - 输出

    /// 最新的计划（预览结果）。
    @Published private(set) var plan: OrganizerPlan?
    /// 正在算计划。
    @Published private(set) var isPlanning = false
    /// 正在执行。
    @Published private(set) var isRunning = false
    /// 执行结果。
    @Published private(set) var runResult: OrganizerRunResult?
    /// 撤销结果。
    @Published private(set) var undoResult: OrganizerUndoResult?
    /// 一句话状态（进度 / 错误）。
    @Published private(set) var statusText: String?
    /// 进度（已完成 / 总数）。
    @Published private(set) var progress: (done: Int, total: Int)?

    /// 目标文件夹的默认名字。
    ///
    /// 默认放在源文件夹**里面**，这样整理完源文件夹就只剩这一个分类好的目录；
    /// 归档目录本身会被扫描时排除掉，所以再点一次也不会把自己的成果再整理一遍。
    static let defaultDestinationName = "整理结果"

    init(request: OrganizerRequest) {
        source = request.suggestedSource
        if let source {
            destination = source.appendingPathComponent(Self.defaultDestinationName, isDirectory: true)
        }
    }

    /// 源文件夹变了：目标跟着走（除非用户手动改过）。
    func setSource(_ url: URL?) {
        source = url
        guard let url else {
            destination = nil
            return
        }
        destination = url.appendingPathComponent(Self.defaultDestinationName, isDirectory: true)
    }

    /// 当前配置对应的选项。
    var options: OrganizerOptions? {
        guard let destination else { return nil }
        return OrganizerOptions(
            dest: destination,
            layout: layout,
            split: splitMedia,
            splitPhotos: splitPhotos,
            includeOthers: includeOthers,
            onConflict: conflictPolicy)
    }

    /// 能不能算计划。
    var canPlan: Bool {
        source != nil && destination != nil && !isPlanning && !isRunning
    }

    /// 能不能执行。
    var canExecute: Bool {
        guard let plan, !plan.entries.isEmpty else { return false }
        return !isRunning
    }

    // MARK: - 算计划

    /// 预览：算一份计划，不动磁盘。
    func buildPlan() {
        guard let source, let options else {
            statusText = "先选一个源文件夹。"
            return
        }
        isPlanning = true
        statusText = "正在读取日期…"
        progress = nil
        runResult = nil
        undoResult = nil

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> OrganizerPlan in
                OrganizerPlanner.plan(sources: [source], options: options) { done, total, note in
                    Task { @MainActor [weak self] in
                        self?.progress = (done, total)
                        self?.statusText = note
                    }
                }
            }.value

            isPlanning = false
            progress = nil
            plan = result
            if result.entries.isEmpty {
                statusText = result.errors.isEmpty
                    ? "这里没有可以整理的文件。"
                    : result.errors.joined(separator: "\n")
            } else {
                statusText = "共 \(result.entries.count) 个文件待整理，跳过 \(result.skipped.count) 个。"
            }
        }
    }

    // MARK: - 执行

    /// 真正执行（只移动 / 复制，不删）。
    func execute() {
        guard let plan else { return }
        isRunning = true
        statusText = "正在整理…"
        progress = nil

        let mode = moveMode
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> OrganizerRunResult in
                OrganizerRunner.execute(plan: plan, mode: mode) { done, total, note in
                    Task { @MainActor [weak self] in
                        self?.progress = (done, total)
                        self?.statusText = note
                    }
                }
            }.value

            isRunning = false
            progress = nil
            runResult = result
            statusText = "已整理 \(result.movedCount) 个文件"
                + (result.failedCount > 0 ? "，\(result.failedCount) 个失败。" : "。")
        }
    }

    /// 撤销上一次整理（读归档目录里的最新日志）。
    func undoLastRun() {
        guard let destination else { return }
        let report = Self.latestReport(in: destination)
        guard let report else {
            statusText = "这个目标文件夹里没有整理日志，没法撤销。"
            return
        }
        isRunning = true
        statusText = "正在撤销…"

        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> OrganizerUndoResult in
                OrganizerRunner.undo(reportURL: report)
            }.value

            isRunning = false
            undoResult = result
            statusText = "已撤销：搬回 \(result.restored) 个，跳过 \(result.skipped) 个"
                + (result.failed > 0 ? "，\(result.failed) 个失败。" : "。")
        }
    }

    /// 归档目录里最新的那份整理日志。
    static func latestReport(in destination: URL) -> URL? {
        let folder = destination.appendingPathComponent(".整理日志", isDirectory: true)
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])
        return entries?
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { left, right in
                let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                return leftDate > rightDate
            }
            .first
    }
}
