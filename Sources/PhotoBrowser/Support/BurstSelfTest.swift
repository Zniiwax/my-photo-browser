import Foundation
import PhotoBrowserCore

/// 连拍阈值的**校准**自检：`PhotoBrowser --selftest-burst <文件夹>`
///
/// 为什么需要它：特征距离的绝对尺度是"这台机器 + 这个模型"给的，
/// 拍脑袋定一个阈值要么把整个库并成一组、要么一张都认不出来。
/// 这里把两类距离的实际分布打出来，阈值就从"两种分布之间"挑：
///
/// - **时间相邻**的成对距离：真正的连拍应该落在这一堆里（小）；
/// - **随便两张**的成对距离：无关照片的距离（大）。
///
/// 只读文件，不写任何东西。
enum BurstSelfTest {

    static func run(folderPath: String) -> Never {
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        print("连拍阈值校准：\(folder.path)")

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await execute(folder: folder)
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }

    private static func execute(folder: URL) async {
        let scanner = MediaScanner(includeVideos: false, batchSize: 64)
        var items: [MediaItem] = []
        for await event in scanner.scan(folder: folder) {
            if case .batch(let batch) = event { items.append(contentsOf: batch) }
        }

        // 元数据（拍摄时间）要补齐，连拍判断全靠它。
        for index in items.indices {
            let metadata = MediaMetadataReader.readImageSync(url: items[index].url)
            items[index].captureDate = metadata.captureDate ?? items[index].captureDate
            items[index].pixelSize = metadata.pixelSize ?? items[index].pixelSize
            items[index].metadataResolved = true
        }

        let catalog = try? MediaCatalog.openDefault()
        let features = catalog?.features(for: items.map(\.id)) ?? [:]
        print("照片 \(items.count) 张，其中有特征值 \(features.count) 张")
        guard features.count >= 10 else {
            print("样本太少（少于 10 张有特征值），先跑一遍内容分析再试。")
            return
        }

        let sorted = items
            .filter { $0.captureDate != nil && features[$0.id] != nil }
            .sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }

        // 拍摄单元：同一张照片的多个格式（RAW / 压缩 RAW / JPEG）折叠成一个。
        // 判重是在单元之间做的 —— 否则每一组「同一张的两个格式」都会被当成重复。
        let shotIndex = ShotIndex(items: items)
        print("拍摄单元：\(items.count) 个文件 → \(shotIndex.shots.count) 个单元")

        // 相邻两张的时间间隔分布 —— 先看清楚"这个库到底有没有连拍"。
        var gaps: [TimeInterval] = []
        for index in 1..<sorted.count {
            gaps.append((sorted[index].captureDate ?? .distantPast)
                .timeIntervalSince(sorted[index - 1].captureDate ?? .distantPast))
        }
        for window in [1.0, 3.0, 10.0, 30.0, 60.0] {
            print(String(format: "相邻间隔 ≤ %.0f 秒：%d 对", window, gaps.filter { $0 <= window }.count))
        }

        // 时间相邻（≤3 秒）的成对距离。
        var near: [Float] = []
        for index in 1..<sorted.count {
            let previous = sorted[index - 1]
            let current = sorted[index]
            let gap = (current.captureDate ?? .distantPast)
                .timeIntervalSince(previous.captureDate ?? .distantPast)
            guard gap <= 3 else { continue }
            near.append(ImageFeature.distance(features[previous.id] ?? [], features[current.id] ?? []))
        }

        // 随便抽 2000 对（间隔至少一小时）当"无关照片"的参照。
        var far: [Float] = []
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func random(_ upper: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % max(upper, 1)
        }
        var attempts = 0
        while far.count < 2000, attempts < 40000, sorted.count > 2 {
            attempts += 1
            let a = sorted[random(sorted.count)]
            let b = sorted[random(sorted.count)]
            guard a.id != b.id else { continue }
            let gap = abs((a.captureDate ?? .distantPast)
                .timeIntervalSince(b.captureDate ?? .distantPast))
            guard gap > 3600 else { continue }
            far.append(ImageFeature.distance(features[a.id] ?? [], features[b.id] ?? []))
        }

        print("时间相邻（≤3 秒）的对：\(near.count) 对")
        print("  \(describe(near))")
        print("无关照片（间隔 >1 小时）：\(far.count) 对")
        print("  \(describe(far))")

        // 拿几个候选阈值看看会分出多少组、标掉多少张 —— 直接看结果挑，不看数字猜。
        for minimum in [2, 3] {
            for threshold in [0.5, 0.6, 0.7, 0.8, 0.9, 1.0] as [Float] {
                var options = BurstDetector.Options()
                options.maxDistance = threshold
                options.minimumCount = minimum
                let groups = BurstDetector.groups(among: items, features: features, options: options)
                let marked = groups.reduce(0) { $0 + $1.others.count }
                print("至少 \(minimum) 张 · 阈值 \(threshold)：\(groups.count) 组，标掉 \(marked) 张")
            }
        }

        // 逐组打出来看 —— 数字再好看，认错了也是白搭。
        //
        // 特别要看两件事：
        // 1. **组有多大、跨多久**：三五张、几秒钟才是连拍；几十张、一两分钟那是"连续按快门"；
        // 2. **首尾距离**：算法只跟上一张比，链子能一路漂 —— 首尾距离远超阈值就说明漂了。
        let probe = BurstDetector.Options()   // 用界面上的默认值
        let groups = BurstDetector.groups(among: items, features: features, options: probe)
        print("按默认设置（≤\(probe.timeWindow) 秒 · 距离 ≤\(probe.maxDistance) · 至少 \(probe.minimumCount) 张）：\(groups.count) 组")
        for (number, group) in groups.enumerated().sorted(by: { $0.element.items.count > $1.element.items.count }).prefix(12) {
            let first = group.items.first?.captureDate ?? .distantPast
            let last = group.items.last?.captureDate ?? .distantPast
            let span = last.timeIntervalSince(first)
            let endpoints = ImageFeature.distance(
                features[group.items.first?.id ?? ""] ?? [],
                features[group.items.last?.id ?? ""] ?? [])
            print(String(
                format: "#%d  %d 张 · 跨 %.1f 秒 · 首尾距离 %.2f%@",
                number + 1, group.items.count, span, endpoints,
                endpoints > probe.maxDistance ? "  ← 链子漂了" : ""))
            for (index, item) in group.items.prefix(6).enumerated() {
                let time = item.captureDate.map { Self.formatter.string(from: $0) } ?? "—"
                var line = "     \(time)  \(item.fileName)"
                if index > 0, group.items.indices.contains(index - 1) {
                    let previous = group.items[index - 1]
                    let gap = (item.captureDate ?? .distantPast)
                        .timeIntervalSince(previous.captureDate ?? .distantPast)
                    let distance = ImageFeature.distance(
                        features[previous.id] ?? [], features[item.id] ?? [])
                    line += String(format: "   (+%.1fs, 距上一张 %.2f)", gap, distance)
                }
                print(line)
            }
            if group.items.count > 6 { print("     …… 还有 \(group.items.count - 6) 张") }
        }

        // 时间闸门之外还有没有"重复"？连拍靠 3 秒窗口兜底，跨时段 / 跨目录的重复
        // 它一张也抓不到。这里把"画面最近的一对"列出来看看漏了多少。
        let burstPairs = Set(groups.flatMap { group in
            zip(group.items, group.items.dropFirst()).map { "\($0.id)|\($1.id)" }
        })
        var nearest: [(a: MediaItem, b: MediaItem, distance: Float)] = []
        let pool = sorted
        for a in 0..<pool.count {
            for b in (a + 1)..<pool.count {
                let distance = ImageFeature.distance(
                    features[pool[a].id] ?? [], features[pool[b].id] ?? [])
                if distance < 0.5 {
                    nearest.append((pool[a], pool[b], distance))
                }
            }
        }
        nearest.sort { $0.distance < $1.distance }
        let missed = nearest.filter { !burstPairs.contains("\($0.a.id)|\($0.b.id)") }
        print("画面距离 < 0.45 的配对：\(nearest.count) 对，其中连拍没抓到的 \(missed.count) 对")
        // 说明一下「没抓到」里混着两类东西，别误读：
        // - **同一张照片的多个格式**（RAW ↔ 压缩 RAW）：故意不算连拍，它们是同一张；
        // - **隔得久一点的重复**：时间窗口之外，本来就抓不到。
        let sameShotPairs = missed.filter { pair in
            let shotA = shotIndex.shotID(for: pair.a)
            let shotB = shotIndex.shotID(for: pair.b)
            return shotA != nil && shotA == shotB
        }
        print("  其中「同一张的不同格式」：\(sameShotPairs.count) 对（按设计不算连拍）")
        for window in [3.0, 10.0, 30.0, 60.0, 120.0, 300.0] {
            let bucket = missed.filter { pair in
                abs((pair.a.captureDate ?? .distantPast)
                    .timeIntervalSince(pair.b.captureDate ?? .distantPast)) <= window
            }
            print(String(format: "  其中相隔 ≤ %.0f 秒：%d 对", window, bucket.count))
        }
        for pair in missed.prefix(15) {
            let gap = abs((pair.a.captureDate ?? .distantPast)
                .timeIntervalSince(pair.b.captureDate ?? .distantPast))
            let minutes = gap / 60
            let gapText = minutes >= 60
                ? String(format: "%.1f 小时", minutes / 60)
                : String(format: "%.0f 分钟", minutes)
            print(String(
                format: "  距离 %.2f · 相隔 %@  %@  ↔  %@",
                pair.distance, gapText, pair.a.fileName, pair.b.fileName))
        }

        // 时间窗口开大一点会怎样？只看组数和"最大一组多大"，先看会不会并成巨无霸。
        print("时间窗口 × 分组结果（阈值 0.8 / 至少 2 张）：")
        for window in [3.0, 10.0, 30.0, 60.0, 120.0, 300.0] {
            var options = BurstDetector.Options()
            options.timeWindow = window
            let result = BurstDetector.groups(among: items, features: features, options: options)
            let marked = result.reduce(0) { $0 + $1.others.count }
            let biggest = result.map(\.items.count).max() ?? 0
            print(String(format: "  %.0f 秒：%d 组，最大一组 %d 张，标掉 %d 张",
                         window, result.count, biggest, marked))
        }

        print("窗口 × 距离阈值 组合：")
        for candidate in [30.0, 60.0, 120.0] {
            for limit in [0.5, 0.6, 0.8] as [Float] {
                var options = BurstDetector.Options()
                options.timeWindow = candidate
                options.maxDistance = limit
                let result = BurstDetector.groups(among: items, features: features, options: options)
                let marked = result.reduce(0) { $0 + $1.others.count }
                let biggest = result.map(\.items.count).max() ?? 0
                let drifted = result.filter { group in
                    ImageFeature.distance(
                        features[group.items.first?.id ?? ""] ?? [],
                        features[group.items.last?.id ?? ""] ?? []) > limit
                }.count
                print(String(format: "  %.0f 秒 · %.1f：%d 组，最大 %d 张，标掉 %d 张，首尾超阈 %d 组",
                             candidate, limit, result.count, biggest, marked, drifted))
            }
        }

        // 想人肉核某一组时：把窗口 / 阈值改成要看的组合，取消注释即可。
        // for (candidate, limit) in [(60.0, Float(0.6))] { …打组名… }
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    /// 打印 p10 / 中位数 / p90 —— 只看均值会被两头带偏。
    private static func describe(_ values: [Float]) -> String {
        guard !values.isEmpty else { return "（没有样本）" }
        let sorted = values.sorted()
        func percentile(_ fraction: Double) -> Float {
            let index = Int((Double(sorted.count - 1) * fraction).rounded())
            return sorted[min(max(index, 0), sorted.count - 1)]
        }
        return String(
            format: "p10 %.1f · 中位 %.1f · p90 %.1f · 最小 %.1f · 最大 %.1f",
            percentile(0.1), percentile(0.5), percentile(0.9), sorted[0], sorted[sorted.count - 1])
    }
}
