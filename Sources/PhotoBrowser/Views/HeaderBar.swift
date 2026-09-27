import SwiftUI

/// 顶部信息区：文件夹名 + 数量 + “•••”菜单。
struct HeaderBar: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if state.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            }

            if state.folderURL != nil {
                menu
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(.bar)
    }

    private var title: String {
        state.folderURL?.lastPathComponent.isEmpty == false
            ? (state.folderURL?.lastPathComponent ?? "摄影文件夹浏览器")
            : "摄影文件夹浏览器"
    }

    private var subtitle: String? {
        guard state.folderURL != nil else {
            return "把一个照片文件夹拖进来，或按 ⌘O 选择文件夹"
        }
        var parts: [String] = []
        if state.isScanning {
            parts.append("正在读取 · 已发现 \(state.counts.stillCount) 张照片")
            if state.counts.video > 0 { parts.append("\(state.counts.video) 个视频") }
        } else {
            parts.append("\(state.counts.stillCount) 张照片")
            parts.append("\(state.counts.video) 个视频")
            if state.issueCount > 0 {
                parts.append("\(state.issueCount) 个文件无法读取")
            }
        }
        return parts.joined(separator: " · ")
    }

    private var menu: some View {
        Menu {
            Button("添加文件夹…") { state.chooseFolder() }
            Button("重新扫描") { state.rescan() }
                .disabled(state.isScanning)

            Divider()

            Picker("排序", selection: $state.sortMode) {
                ForEach(AppState.SortMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)

            Toggle("显示视频", isOn: $state.showVideos)

            Divider()

            Button("在访达中显示") { state.revealInFinder() }
            Button("关闭文件夹") { state.closeFolder() }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
    }
}
