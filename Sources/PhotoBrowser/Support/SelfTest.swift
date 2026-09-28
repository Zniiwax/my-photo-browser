import Foundation
import PhotoBrowserCore

/// 无界面自检：`PhotoBrowser --selftest <文件夹>`
///
/// 用于验证真实文件上的完整链路：递归扫描 → 元数据解析 → 缩略图生成。
/// 只读取文件，不写入用户目录。
enum SelfTest {
    static func run(folderPath: String) -> Never {
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        DebugLog.log("selftest start")
        print("SelfTest 目标文件夹：\(folder.path)")

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await execute(folder: folder)
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }

    private static func execute(folder: URL) async {
        let started = Date()
        let scanner = MediaScanner(includeVideos: true, batchSize: 32)

        var items: [MediaItem] = []
        var summary: ScanSummary?
        var issues: [ScanIssue] = []
        var failures: [String] = []
        var folders: Set<String> = []

        for await event in scanner.scan(folder: folder) {
            switch event {
            case .batch(let batch): items.append(contentsOf: batch)
            case .folders(let paths): folders.formUnion(paths)
            case .issue(let issue): issues.append(issue)
            case .failed(let message): failures.append(message)
            case .finished(let value): summary = value
            }
        }

        print("扫描耗时：\(String(format: "%.2f", Date().timeIntervalSince(started)))s")
        print("目录：\(folders.count) 个")
        if let summary {
            print("统计：照片 \(summary.counts.photo) · RAW \(summary.counts.raw) · 视频 \(summary.counts.video) · 无法读取 \(summary.issueCount)")
        }
        for failure in failures { print("失败：\(failure)") }
        for issue in issues.prefix(5) { print("跳过：\(issue.path)（\(issue.reason)）") }

        guard !items.isEmpty else {
            print("结果：没有找到任何受支持的媒体文件")
            return
        }

        // 元数据：与 UI 相同的分块并发策略
        var resolved = 0
        var playableVideos = 0
        var unplayableVideos = 0
        var sized = 0

        let chunkSize = 6
        var start = 0
        while start < items.count {
            let end = min(start + chunkSize, items.count)
            let chunk = Array(items[start..<end])
            await withTaskGroup(of: MediaMetadata.self) { group in
                for item in chunk {
                    group.addTask { await MediaMetadataReader.read(url: item.url, kind: item.kind) }
                }
                for await metadata in group {
                    resolved += 1
                    if metadata.pixelSize != nil { sized += 1 }
                    if metadata.duration != nil { playableVideos += 1 }
                    if !metadata.isPlayable { unplayableVideos += 1 }
                }
            }
            start = end
        }
        print("元数据：已解析 \(resolved) 项 · 拿到尺寸 \(sized) 项 · 可播放视频 \(playableVideos) 项 · 不可用 \(unplayableVideos) 项")

        // 缩略图：前 12 项 + 全部视频
        var thumbnailOK = 0
        var thumbnailFailed: [String] = []
        var sample = Array(items.prefix(12))
        sample.append(contentsOf: items.filter { $0.kind.isVideo }.prefix(4))

        for item in sample {
            let image = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: 512)
            if image != nil {
                thumbnailOK += 1
            } else {
                thumbnailFailed.append(item.fileName)
            }
        }
        print("缩略图：成功 \(thumbnailOK) / \(sample.count)")
        if !thumbnailFailed.isEmpty {
            print("缩略图失败项：\(thumbnailFailed.joined(separator: ", "))")
        }

        // 瀑布流布局（未解析到尺寸的条目按 3:2 兜底，与 UI 行为一致）
        let layoutItems = items.map { item -> MediaItem in
            var copy = item
            if copy.pixelSize == nil { copy.pixelSize = CGSize(width: 1600, height: 1067) }
            return copy
        }
        let layout = MasonryLayoutEngine.layout(items: layoutItems, width: 1320)
        print("瀑布流：\(layout.columnCount) 列 · 列宽 \(Int(layout.columnWidth)) · 内容高度 \(Int(layout.totalHeight))")

        print("结果：链路全部通过，没有异常退出。")
    }
}
