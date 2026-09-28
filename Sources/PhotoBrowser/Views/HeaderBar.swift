import SwiftUI
import PhotoBrowserCore

/// 顶部信息区：文件夹名 + 数量 + “•••”菜单。
struct HeaderBar: View {
    @ObservedObject var state: AppState
    @State private var isHoveringTitle = false
    @State private var isLayoutPickerPresented = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            titleBlock

            if state.hasSelection {
                selectionBar
            }

            Spacer(minLength: 8)

            if state.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
            }

            if state.folderURL != nil {
                layoutMenu
            }

            if state.folderURL != nil {
                menu
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(.bar)
    }

    /// 有选中项时出现：数量 + 删除 + 取消。
    private var selectionBar: some View {
        HStack(spacing: 10) {
            Text("已选 \(state.selectionCount) 项")
                .font(DS.Text.primaryEmphasis)
                .monospacedDigit()

            Button("移到废纸篓") { state.deleteSelection() }
                .buttonStyle(.borderless)
                .font(DS.Text.primary)
                .help("移到废纸篓（⌘⌫）")

            Button("取消") { state.clearSelection() }
                .buttonStyle(.borderless)
                .font(DS.Text.primary)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(DS.Surface.card, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.Surface.hairline))
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    /// 常驻的排版入口。没选中照片时置灰 —— 用提示说明怎么开始选。
    private var layoutMenu: some View {
        Button {
            isLayoutPickerPresented = true
        } label: {
            Label("排版", systemImage: "square.grid.2x2")
                .font(DS.Text.primary)
        }
        .buttonStyle(.plain)
        .disabled(!state.hasSelection)
        .help(state.hasSelection
              ? "把选中的 \(state.selectionCount) 张排成一张版式图"
              : "先勾选照片：鼠标移到缩略图左上角会出现选择圈，也可以按住 ⌘ 点击多选")
        .popover(isPresented: $isLayoutPickerPresented, arrowEdge: .bottom) {
            LayoutPickerList(availableCount: state.selectionCount) { kind in
                isLayoutPickerPresented = false
                state.openLayoutStudio(kind: kind)
            }
        }
    }

    /// 标题区：App 名或当前文件夹名 + 数量副标题。
    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title)
                    .font(DS.Text.title)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if state.folderURL != nil {
                    // 文件夹切换入口：下拉箭头（原生菜单，避免影响标题样式）
                    folderSwitcher
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(DS.Text.primary)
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
                .font(DS.Text.captionEmphasis)
                .foregroundStyle(isHoveringTitle ? Color.primary : Color.secondary)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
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

            Picker("顺序", selection: $state.sortOrder) {
                ForEach(MediaSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.inline)

            Toggle("显示视频", isOn: $state.showVideos)

            Toggle("RAW / JPEG 成对删除", isOn: $state.deletePairedRawJPEG)
                .help("删除照片时，连同同名的 RAW / JPEG 一起移到废纸篓")

            Picker("显示密度", selection: $state.density) {
                ForEach(MasonryDensity.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.inline)

            Divider()

            Picker("外观", selection: $state.appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(DS.Text.iconLarge)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
    }
}
