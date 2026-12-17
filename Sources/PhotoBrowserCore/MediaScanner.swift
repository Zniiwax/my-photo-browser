import Foundation

/// 扫描过程中的单个失败项（例如无权限的子目录）。
public struct ScanIssue: Sendable, Identifiable, Hashable {
    public var id: String { path }
    public let path: String
    public let reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// 扫描汇总信息。
public struct ScanSummary: Sendable {
    public var folderPath: String
    public var counts: MediaCounts
    public var issueCount: Int
    public var elapsed: TimeInterval

    public init(folderPath: String, counts: MediaCounts, issueCount: Int, elapsed: TimeInterval) {
        self.folderPath = folderPath
        self.counts = counts
        self.issueCount = issueCount
        self.elapsed = elapsed
    }
}

/// 扫描事件流。
public enum ScanEvent: Sendable {
    case batch([MediaItem])
    /// 扫到的一个目录（含起始目录）。侧栏的目录结构靠它还原 ——
    /// 扫描本来就走过每个子目录，顺手上报比事后再遍历一遍省事，也不会有第二份真相。
    case folders([String])
    case issue(ScanIssue)
    case failed(String)
    case finished(ScanSummary)
}

/// 递归扫描文件夹，渐进式产出媒体条目。
/// 设计要点：
/// - 逐目录自然排序（localizedStandardCompare），保证默认顺序稳定；
/// - 分批产出，UI 可以边扫描边展示；
/// - 单个目录/文件失败不会中断整体扫描；
/// - 通过 AsyncStream 的终止回调支持取消。
public struct MediaScanner: Sendable {
    public var includeVideos: Bool
    public var batchSize: Int
    public var maxDepth: Int

    public init(includeVideos: Bool = true, batchSize: Int = 64, maxDepth: Int = 32) {
        self.includeVideos = includeVideos
        self.batchSize = batchSize
        self.maxDepth = maxDepth
    }

    public static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
        .isPackageKey, .fileSizeKey, .totalFileAllocatedSizeKey,
        .contentModificationDateKey, .creationDateKey, .nameKey
    ]

    public func scan(folder: URL) -> AsyncStream<ScanEvent> {
        let includeVideos = self.includeVideos
        let batchSize = max(1, self.batchSize)
        let maxDepth = max(1, self.maxDepth)
        // 起点也规范化：否则根报的是 `/var/...`、子目录却是 `/private/var/...`，
        // 同一棵树被劈成两半（侧栏的目录结构就是这么来的）。
        let folder = MediaPath.canonical(folder.standardizedFileURL)

        return AsyncStream<ScanEvent> { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let started = Date()
                var counts = MediaCounts()
                var issueCount = 0
                var pending: [MediaItem] = []
                pending.reserveCapacity(batchSize)

                func flush() {
                    guard !pending.isEmpty else { return }
                    continuation.yield(.batch(pending))
                    pending.removeAll(keepingCapacity: true)
                }

                // 起始目录校验：区分“没有权限”与“空文件夹”。
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else {
                    continuation.yield(.failed("文件夹不存在或已被移动。"))
                    continuation.yield(.finished(ScanSummary(
                        folderPath: folder.path, counts: counts, issueCount: issueCount,
                        elapsed: Date().timeIntervalSince(started))))
                    continuation.finish()
                    return
                }

                do {
                    _ = try FileManager.default.contentsOfDirectory(
                        at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                } catch {
                    continuation.yield(.failed("没有权限读取该文件夹，请重新选择或检查“隐私与安全性”中的文件访问权限。"))
                    continuation.yield(.finished(ScanSummary(
                        folderPath: folder.path, counts: counts, issueCount: issueCount,
                        elapsed: Date().timeIntervalSince(started))))
                    continuation.finish()
                    return
                }

                var stack: [(url: URL, depth: Int)] = [(folder, 0)]

                while let current = stack.popLast() {
                    if Task.isCancelled { break }

                    // 目录结构：先把「这里有个文件夹」报上去，读不了也一样要报 ——
                    // 侧栏该显示它（哪怕里面一个素材都没有）。
                    continuation.yield(.folders([MediaPath.canonical(current.url.path)]))

                    let entries: [URL]
                    do {
                        entries = try Self.sortedContents(of: current.url)
                    } catch {
                        issueCount += 1
                        continuation.yield(.issue(ScanIssue(
                            path: current.url.path,
                            reason: (error as NSError).localizedDescription)))
                        continue
                    }

                    var subdirectories: [URL] = []

                    for entry in entries {
                        if Task.isCancelled { break }
                        let values = try? entry.resourceValues(forKeys: Set(Self.resourceKeys))
                        let isSymlink = values?.isSymbolicLink ?? false
                        let isDirectory = values?.isDirectory ?? false

                        if isDirectory {
                            // 不跟随符号链接，避免环路；不进入 App 包（如 .photoslibrary）。
                            let isPackage = values?.isPackage ?? false
                            // 也不进自己的导出目录 —— 里面装的是排版成品（PNG/JPG），
                            // 扫进来只会在照片墙里多出一堆不是照片的东西。
                            let isExportFolder = entry.lastPathComponent == ExportDirectory.folderName
                            if !isSymlink && !isPackage && !isExportFolder
                                && current.depth + 1 <= maxDepth {
                                subdirectories.append(entry)
                            }
                            continue
                        }

                        if isSymlink { continue }
                        // 排版成品直接写在选中的文件夹里，扫描时跳过 —— 否则照片墙会
                        // 凭空多出一堆自己刚导出的 PNG/JPG（判据见 ExportNaming）。
                        if ExportNaming.isExportProduct(entry.lastPathComponent) { continue }
                        guard let kind = SupportedFormats.kind(for: entry) else { continue }
                        if kind.isVideo && !includeVideos { continue }

                        let size = Int64(values?.fileSize ?? values?.totalFileAllocatedSize ?? 0)
                        let fileDate = values?.creationDate ?? values?.contentModificationDate
                        let item = MediaItem(
                            url: entry,
                            kind: kind,
                            fileSize: size,
                            fileDate: fileDate)
                        pending.append(item)
                        counts.add(kind)

                        if pending.count >= batchSize { flush() }
                    }

                    // 子目录按名称顺序深度优先展开。
                    for directory in subdirectories.reversed() {
                        stack.append((directory, current.depth + 1))
                    }
                }

                flush()
                continuation.yield(.finished(ScanSummary(
                    folderPath: folder.path,
                    counts: counts,
                    issueCount: issueCount,
                    elapsed: Date().timeIntervalSince(started))))
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 目录内容，隐藏文件跳过，按 Finder 风格自然顺序排序。
    static func sortedContents(of directory: URL) throws -> [URL] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: resourceKeys,
            options: [.skipsHiddenFiles])
        return urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
}
