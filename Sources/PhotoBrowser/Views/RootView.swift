import SwiftUI
import UniformTypeIdentifiers
import PhotoBrowserCore

struct RootView: View {
    @ObservedObject var state: AppState
    @State private var gridKeys = GridKeyMonitor()

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HeaderBar(state: state)
                Divider().opacity(0.6)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let item = state.currentViewerItem {
                ViewerView(state: state, item: item)
                    .transition(.opacity)
                    .zIndex(1)
            }

            bannerLayer
        }
        .frame(minWidth: 660, minHeight: 480)
        .background(WindowConfigurator())
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $state.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if state.isDropTargeted {
                dropHighlight
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state.isDropTargeted)
        .animation(.easeInOut(duration: 0.2), value: state.currentViewerItem?.id)
        .onAppear {
            state.onAppear()
            wireGridKeys()
            gridKeys.start()
        }
        .onDisappear { gridKeys.stop() }
        .sheet(item: $state.layoutStudio) { request in
            LayoutStudioView(state: state, request: request)
        }
        .sheet(item: $state.aiStudio) { request in
            AIStudioView(state: state, request: request)
        }
        .sheet(item: $state.organizer) { request in
            OrganizerView(state: state, request: request)
        }
        .confirmationDialog(
            "清理孤儿 RAW？",
            isPresented: Binding(
                get: { state.orphanRawCleanupRequest != nil },
                set: { if !$0 { state.cancelOrphanRawCleanup() } }),
            titleVisibility: .visible
        ) {
            Button("移到废纸篓", role: .destructive) { state.performOrphanRawCleanup() }
            Button("取消", role: .cancel) { state.cancelOrphanRawCleanup() }
        } message: {
            if let request = state.orphanRawCleanupRequest {
                Text(orphanCleanupMessage(request))
            }
        }
    }

    /// 确认框里的话：说清楚要删多少、占多大、删了会怎样。
    private func orphanCleanupMessage(_ request: OrphanRawCleanupRequest) -> String {
        let samples = request.samples.joined(separator: "、")
        let more = request.count > request.samples.count ? " 等" : ""
        return "\(request.count) 个 RAW 的同组文件已经没了，删掉能腾出 \(MediaFormat.bytes(request.totalBytes))。\(samples)\(more) 会移到废纸篓，可以撤销。"
    }

    /// 网格键盘接线。
    ///
    /// 这个监听一直挂着，靠 `isActive` 决定当下该不该接管 —— 查看器、排版面板、
    /// 输入框里打字时都放行，否则会出现「在面板里敲空格，后面的网格跟着动」。
    private func wireGridKeys() {
        gridKeys.isActive = { [weak state] in
            guard let state else { return false }
            return state.phase == .gallery
                && state.currentViewerItem == nil
                && state.layoutStudio == nil
                && state.aiStudio == nil
                && state.isLayoutPickerPresented == false
                && state.displayItems.isEmpty == false
        }
        gridKeys.columnCount = { [weak state] in state?.gridColumnCount ?? 1 }
        gridKeys.onMove = { [weak state] offset in state?.moveSelection(by: offset) }
        gridKeys.onOpen = { [weak state] in
            guard let state else { return }
            guard let id = state.focusedItem?.id else { return }
            state.openViewer(itemID: id)
        }
        gridKeys.onCancel = { [weak state] in
            // ESC 的统一出口：先退出「找相似」，再退出选中。
            state?.cancelCurrentContext()
        }
        gridKeys.onRate = { [weak state] value in state?.setRating(value) }
        gridKeys.onFlag = { [weak state] flag in state?.setFlag(flag) }
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .empty:
            EmptyStateView(state: state)
        case .scanning, .gallery:
            // 保持同一个分支，避免扫描结束切到 .gallery 时照片墙被重建。
            HStack(spacing: 0) {
                if state.showSidebar {
                    WorkspaceSidebar(state: state)
                    Divider()
                }
                Group {
                    if state.displayItems.isEmpty && state.isScanning {
                        ScanningPlaceholderView()
                    } else if state.displayItems.isEmpty {
                        filteredEmptyState
                    } else {
                        GalleryView(state: state)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if state.showInspector {
                    Divider()
                    InspectorPanel(state: state)
                }
            }
        case .emptyFolder:
            MessageStateView(
                state: state,
                symbol: "photo.on.rectangle",
                title: "没有找到支持的照片或视频",
                message: "可以尝试选择包含 JPG、HEIC、RAW 或视频的文件夹。",
                primaryTitle: "重新选择文件夹",
                primaryAction: { state.chooseFolder() })
        case .failed(let message):
            MessageStateView(
                state: state,
                symbol: "exclamationmark.triangle",
                title: "无法读取这个文件夹",
                message: message,
                primaryTitle: "重新选择文件夹",
                primaryAction: { state.chooseFolder() })
        }
    }

    /// 这个文件夹里有东西，但被筛没了。
    ///
    /// 最典型的一种：整个文件夹只有视频，而「显示视频」是关的 —— 光看网格像是个空文件夹，
    /// 所以这里要说清楚是「被藏起来了」，并给一个一步就能看到的出口。
    @ViewBuilder
    private var filteredEmptyState: some View {
        if state.isSearching {
            MessageStateView(
                state: state,
                symbol: "magnifyingglass",
                title: "没有匹配的照片",
                message: searchEmptyMessage,
                primaryTitle: "清除搜索",
                primaryAction: { state.searchText = "" })
        } else if state.hiddenVideoCount > 0 {
            MessageStateView(
                state: state,
                symbol: "film.stack",
                title: "这里只有视频",
                message: "这个文件夹里有 \(state.hiddenVideoCount) 个视频，当前被「显示视频」开关挡住了。",
                primaryTitle: "显示视频",
                primaryAction: { state.showVideos = true })
        } else if let reason = state.emptyReasonFromFilters {
            // 空不是因为这个文件夹里没有东西，而是被主题 / 找相似 / 旗标筛掉了。
            // 这时候文案不能甩锅给文件夹（路径为空时还会打出一个空的「」），
            // 出口也不能只清文件夹范围 —— 那是个点了没反应的死路。
            MessageStateView(
                state: state,
                symbol: "line.3.horizontal.decrease.circle",
                title: "当前筛选下没有照片",
                message: reason,
                primaryTitle: "清除筛选",
                primaryAction: { state.clearAllScoping() })
        } else {
            MessageStateView(
                state: state,
                symbol: "photo.on.rectangle",
                title: "这个文件夹里没有素材",
                message: folderEmptyMessage,
                primaryTitle: "回到全部素材",
                primaryAction: { state.clearAllScoping() })
        }
    }

    /// 真的什么都没有时那句话。路径为空时不能说「「」下面没有素材」。
    private var folderEmptyMessage: String {
        guard let path = state.selectedPath else {
            return "当前工作区里暂时没有照片或视频。"
        }
        return "「\(URL(fileURLWithPath: path).lastPathComponent)」下面暂时没有照片或视频。"
    }

    /// 没搜到时给一句有用的：是没分析过，还是真没有。
    private var searchEmptyMessage: String {
        let labels = state.searchLabels
        let hint = labels.isEmpty ? "" : "（映射到标签：\(labels.joined(separator: " / "))）"
        return """
        「\(state.searchText)」没有命中任何照片。\(hint)
        按内容找照片需要先分析过：更多菜单 → 分析照片内容（AI 分类）。
        """
    }

    @ViewBuilder
    private var bannerLayer: some View {
        if let banner = state.banner {
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Text(banner.text)
                        .font(DS.Text.primary)
                        .lineLimit(2)
                    if let actionTitle = banner.actionTitle {
                        Button(actionTitle) {
                            banner.action?()
                            state.dismissBanner()
                        }
                        .buttonStyle(.link)
                        .font(DS.Text.primaryEmphasis)
                    }
                    Button {
                        state.dismissBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(DS.Text.captionEmphasis)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Surface.hairline))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 26)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .allowsHitTesting(true)
        }
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 3)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                    .fill(Color.accentColor.opacity(0.06)))
            .overlay(alignment: .top) {
                Text("松开以打开这个文件夹（会替换当前文件夹）")
                    .font(DS.Text.primaryEmphasis)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 70)
            }
            .padding(6)
            .allowsHitTesting(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let boxes = providers.map(ItemProviderBox.init(provider:))
        Task { @MainActor in
            for box in boxes {
                if let url = await DropResolver.folderURL(from: box) {
                    state.openFolder(url)
                    return
                }
            }
            state.showBanner("请拖入一个文件夹。")
        }
        return true
    }
}

/// 正在扫描、但还没有可显示照片时的轻量占位。
struct ScanningPlaceholderView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("正在读取文件夹…")
                .font(DS.Text.primary)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 空文件夹 / 无权限等通用信息页。
struct MessageStateView: View {
    @ObservedObject var state: AppState
    let symbol: String
    let title: String
    let message: String
    let primaryTitle: String
    let primaryAction: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(DS.Text.illustration)
                    .foregroundStyle(.tertiary)
                Text(title)
                    .font(DS.Text.title)
                Text(message)
                    .font(DS.Text.primary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
            Spacer()

            AppearancePicker(state: state)
                .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
