import SwiftUI
import PhotoBrowserCore

/// 顶部信息区：文件夹名 + 数量 + “•••”菜单。
struct HeaderBar: View {
    @ObservedObject var state: AppState
    @State private var isHoveringTitle = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            titleBlock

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

    /// 标题区：App 名或当前文件夹名 + 数量副标题。
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if state.folderURL != nil {
                    // 文件夹切换入口：下拉箭头（原生菜单，避免影响标题样式）
                    folderSwitcher
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var folderSwitcher: some View {
        Menu {
            folderMenuItems
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isHoveringTitle ? Color.primary : Color.secondary)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(isHoveringTitle ? 0.10 : 0))
                )
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHoveringTitle = $0 }
        .accessibilityLabel("切换文件夹")
        .help("切换文件夹（⌘O）")
    }

    /// 文件夹级操作：切换 / 定位 / 关闭。
    @ViewBuilder
    private var folderMenuItems: some View {
        Button("打开文件夹…") { state.chooseFolder() }
        Button("在访达中显示") { state.revealInFinder() }
        Divider()
        Button("关闭文件夹") { state.closeFolder() }
    }

    private var title: String {
        state.folderURL?.lastPathComponent.isEmpty == false
            ? (state.folderURL?.lastPathComponent ?? "Photo Browser")
            : "Photo Browser"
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

            Picker("显示密度", selection: $state.density) {
                ForEach(MasonryDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.inline)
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
