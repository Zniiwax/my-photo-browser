import Foundation
import CoreGraphics
import PhotoBrowserCore

/// 无界面自检：`PhotoBrowser --selftest-layout <文件夹>`
///
/// 把每个排版各出一张，打印几何与取色，用来和 skill 版的 `compose.py` 对齐。
/// 只读照片、只写临时目录。
enum LayoutSelfTest {

    static func run(folderPath: String) -> Never {
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBrowserLayoutSelfTest", isDirectory: true)
        print("排版自检 · 目标文件夹：\(folder.path)")
        print("输出目录：\(output.path)")

        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await execute(folder: folder, output: output)
            semaphore.signal()
        }
        semaphore.wait()
        exit(0)
    }

    private static func execute(folder: URL, output: URL) async {
        let scanner = MediaScanner(includeVideos: false, batchSize: 64)
        var found: [MediaItem] = []
        for await event in scanner.scan(folder: folder) {
            if case .batch(let items) = event { found.append(contentsOf: items) }
        }

        // 优先用 JPEG / PNG：RAW 的解码差异会和 skill 版拉开对照意义。
        let preferred = found.filter { $0.kind == .photo }
        let pool = preferred.isEmpty ? found : preferred
        guard pool.count >= 4 else {
            print("照片不够（需要至少 4 张），无法自检排版。")
            return
        }
        let sample = Array(pool.prefix(4))
        print("取样：\(sample.map(\.fileName).joined(separator: ", "))")
        print("")

        var images: [CGImage] = []
        for item in sample {
            guard let image = LayoutImageLoader.load(url: item.url) else {
                print("读图失败：\(item.fileName)")
                return
            }
            images.append(image)
        }

        var failures = 0
        for kind in LayoutKind.allCases {
            let options = LayoutOptions.defaults(for: kind)
            guard let plan = LayoutPlanner.plan(kind: kind, options: options, sources: images) else {
                print("\(kind.rawValue)：规划失败")
                failures += 1
                continue
            }

            let started = Date()
            guard let rendered = LayoutRenderer.render(plan: plan, sources: images) else {
                print("\(kind.rawValue)：渲染失败")
                failures += 1
                continue
            }
            let elapsed = Date().timeIntervalSince(started)

            var written = "-"
            do {
                let url = try LayoutExporter.write(rendered, into: output, name: kind.rawValue)
                written = url.lastPathComponent
            } catch {
                print("\(kind.rawValue)：导出失败 \(error.localizedDescription)")
                failures += 1
            }

            let colors = plan.colors
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.hex)\(plan.sampledColors.contains($0.key) ? "(取色)" : "(指定)")" }
                .joined(separator: " ")
            let geometry = plan.geometry
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\(format($0.value))" }
                .joined(separator: " ")

            print("\(kind.rawValue)")
            print("  画布：\(plan.width)×\(plan.height)  图层 \(plan.layers.count) 层")
            if !colors.isEmpty { print("  颜色：\(colors)") }
            print("  几何：\(geometry)")
            if !plan.notes.isEmpty { print("  提示：\(plan.notes.map(describe).joined(separator: " · "))") }
            print("  耗时：\(String(format: "%.3f", elapsed))s  文件：\(written)")
        }

        print("")
        print(failures == 0
            ? "结果：\(LayoutKind.allCases.count) 个排版全部出图成功。"
            : "结果：\(failures) 个排版失败。")
    }

    private static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.3f", value)
    }

    private static func describe(_ note: LayoutNoteKind) -> String {
        switch note {
        case .belowRecommended(let selected, let recommended):
            return "只选了 \(selected) 张（推荐 \(recommended) 张），会用兜底方案"
        case .truncated(let used, let ignored):
            return "用了 \(used) 张，忽略 \(ignored) 张"
        case .tilesDerivedFromSinglePhoto:
            return "从同一张里截了几块当小图"
        case .stripSplitFromSinglePhoto:
            return "把大图横切三段当小图条"
        case .framesReused:
            return "照片不够条数，循环复用"
        case .clampedGeometry:
            return "参数把某块挤没了，已按最小尺寸处理"
        }
    }
}
