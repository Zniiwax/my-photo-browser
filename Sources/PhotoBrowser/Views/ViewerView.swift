import SwiftUI
import AVKit
import PhotoBrowserCore

/// 沉浸式查看器：同一窗口内的深色图层，ESC 返回瀑布流。
struct ViewerView: View {
    @ObservedObject var state: AppState
    let item: MediaItem

    @StateObject private var model = ViewerModel()
    @State private var monitor = ViewerKeyMonitor()
    @State private var wantsThumbnailStrip: Bool
    @State private var wantsInfoPanel: Bool
    @State private var windowWidth: CGFloat = 0
    @State private var pointerState = ViewerPointerState()
    @Environment(\.viewerTheme) private var theme

    init(state: AppState, item: MediaItem) {
        self.state = state
        self.item = item
        _wantsThumbnailStrip = State(initialValue: state.persistence.showViewerThumbnails)
        _wantsInfoPanel = State(initialValue: state.persistence.showViewerInfo)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                topBar
                Divider().overlay(theme.hairline)

                HStack(spacing: 0) {
                    if showThumbnailStrip {
                        ViewerThumbnailStrip(
                            items: state.displayItems,
                            currentID: item.id) { id in
                                state.openViewer(itemID: id)
                            }
                            .onHover { pointerState.isOverPanel = $0 }
                        Divider().overlay(theme.hairline)
                    }

                    // 大图 + 悬浮控制条（控制条跟着图片区域居中）
                    ZStack {
                        stage
                        if model.showControls {
                            VStack {
                                Spacer()
                                if model.isVideo {
                                    indexPill.padding(.bottom, 22)
                                } else {
                                    controlBar.padding(.bottom, 26)
                                }
                            }
                            .transition(.opacity)
                            .allowsHitTesting(true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if showInfoPanel {
                        Divider().overlay(theme.hairline)
                        ViewerInfoPanel(
                            item: item,
                            details: model.details,
                            rating: state.rating(for: item.id),
                            onRate: { value in state.setRating(value, for: [item.id]) },
                            companions: state.companions(of: item),
                            onDeleteCompanions: { state.deleteCompanions(of: item) },
                            isOrphanRaw: state.isOrphanRaw(item))
                            .onHover { pointerState.isOverPanel = $0 }
                    }
                }
            }
            .onAppear { windowWidth = geometry.size.width }
            .onChange(of: geometry.size.width) { _, newValue in windowWidth = newValue }
        }
        .background(
            theme.canvas
                .ignoresSafeArea()
        )
        .onContinuousHover { phase in
            switch phase {
            case .active:
                model.revealControls()
            case .ended:
                model.hideControls()
            }
        }
        .onAppear {
            model.prepare(for: item)
            installMonitor()
        }
        .onDisappear {
            monitor.stop()
            model.stopVideo()
        }
        .onChange(of: item.id) { _, _ in
            model.prepare(for: item)
        }
    }

    // MARK: - 面板可见性

    /// 窗口太窄时自动收起，优先保证大图的面积。
    private var showThumbnailStrip: Bool {
        wantsThumbnailStrip && windowWidth >= 1020
    }

    private var showInfoPanel: Bool {
        wantsInfoPanel && windowWidth >= 880
    }

    private func toggleThumbnailStrip() {
        wantsThumbnailStrip.toggle()
        state.persistence.showViewerThumbnails = wantsThumbnailStrip
        model.revealControls()
    }

    private func toggleInfoPanel() {
        wantsInfoPanel.toggle()
        state.persistence.showViewerInfo = wantsInfoPanel
        model.revealControls()
    }

    // MARK: - 大图

    @ViewBuilder
    private var stage: some View {
        if item.kind.isVideo {
            VideoStageView(item: item, model: model)
        } else {
            ZoomableImageView(item: item, model: model)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(DS.Text.primaryEmphasis)
                    .foregroundStyle(theme.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(DS.Text.secondary)
                    .foregroundStyle(theme.inactive)
            }

            Spacer(minLength: 8)

            PanelToggleButton(
                systemName: "sidebar.left",
                isOn: wantsThumbnailStrip && showThumbnailStrip,
                help: "缩略图列表（T）",
                action: toggleThumbnailStrip)

            PanelToggleButton(
                systemName: "info.circle",
                isOn: wantsInfoPanel && showInfoPanel,
                help: "图片信息（I）",
                action: toggleInfoPanel)

            // 用 AI 改这一张。打开的是同一个工作台，只是队列里只有它一张。
            Button {
                state.openAIStudio(with: [item])
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(DS.Text.primaryEmphasis)
                    // 和排版、删除同一档：这是动作按钮，不是开关。
                    .foregroundStyle(theme.primary)
                    .frame(width: 26, height: 26)
                    .background(theme.circle, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("AI 编辑")
            .help("用 AI 改这一张")

            // 用当前这一张做版式图。要多张就回瀑布流先选好 —— 两条路径各管一件事。
            //
            // 这里必须是普通 Button，不能是 Menu：Menu 走 .borderlessButton 样式时
            // 不画 label 的背景，在这一排圆按钮里会没底座、而且和邻居不在一条线上。
            //
            // 图标选「四格」：rectangle.3.group 和左边的侧栏开关同属 macOS 的面板布局
            // 图标家族，而且三个方块大小不一、互相错开，构图本身就不对称；
            // photo.artframe 的内芯重心偏下，小尺寸下也不够端正。
            Button {
                model.isLayoutPickerPresented = true
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(DS.Text.primaryEmphasis)
                    // 这一排里 PanelToggleButton 的 0.5 是「开关关掉」的颜色；
                    // 排版是动作按钮（和删除同类），要用 0.85 那一档，
                    // 否则会比邻居暗一档，看着像被禁用了。
                    .foregroundStyle(theme.primary)
                    .frame(width: 26, height: 26)
                    .background(theme.circle, in: Circle())
            }
            .buttonStyle(.plain)
            // square.grid.2x2 的系统自带名称是「网格视图」，对读屏来说是错的语义。
            .accessibilityLabel("排版")
            .help("用这一张做版式图")
            .popover(isPresented: $model.isLayoutPickerPresented, arrowEdge: .bottom) {
                LayoutPickerList(availableCount: 1) { kind in
                    model.isLayoutPickerPresented = false
                    state.openLayoutStudio(with: [item], kind: kind)
                }
            }

            Button {
                state.deleteFromContext()
            } label: {
                Image(systemName: "trash")
                    .font(DS.Text.primaryEmphasis)
                    .foregroundStyle(theme.primary)
                    .frame(width: 26, height: 26)
                    .background(theme.circle, in: Circle())
            }
            .buttonStyle(.plain)
            .help("移到废纸篓（⌘⌫）")

            Button {
                state.closeViewer()
            } label: {
                Image(systemName: "xmark")
                    .font(DS.Text.secondaryEmphasis)
                    .foregroundStyle(theme.active)
                    .frame(width: 26, height: 26)
                    .background(theme.circleActive, in: Circle())
            }
            .buttonStyle(.plain)
            .help("退出查看器（ESC）")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(theme.bar)
    }

    private var subtitle: String {
        var parts: [String] = []
        switch item.kind {
        case .photo: parts.append("照片")
        case .raw: parts.append("RAW")
        case .video: parts.append(model.videoFailed ? "视频（不支持播放）" : "视频")
        }
        if let size = item.pixelSize, size.width > 1, size.height > 1 {
            parts.append("\(Int(size.width)) × \(Int(size.height))")
        }
        if item.kind.isVideo, let duration = item.durationText {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    private var indexPill: some View {
        Text(indexText)
            .font(DS.Text.secondary)
            .monospacedDigit()
            .foregroundStyle(theme.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(theme.panel, in: Capsule())
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            Text(indexText)
                .font(DS.Text.secondary)
                .monospacedDigit()
                .foregroundStyle(theme.secondary)
                .padding(.trailing, 4)

            separator

            Button {
                model.zoomOut()
            } label: {
                Image(systemName: "minus")
                    .frame(width: 26, height: 24)
            }
            .disabled(model.isAtFit)
            .help("缩小（-）")

            Button {
                model.toggleActualSize()
            } label: {
                Text(model.zoomLabel)
                    .font(DS.Text.secondary)
                    .monospacedDigit()
                    .frame(minWidth: 62)
                    .frame(height: 24)
            }
            .help("适应窗口 ↔ 100%（快捷键 1）")

            Button {
                model.zoomIn()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 26, height: 24)
            }
            .disabled(model.zoom >= ViewerModel.maxZoom)
            .help("放大（+）")

            separator

            Button {
                WindowHelper.toggleFullScreen()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .frame(width: 26, height: 24)
            }
            .help("全屏（F）")
        }
        .buttonStyle(.plain)
        .font(DS.Text.primary)
        .foregroundStyle(theme.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.hairline))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .environment(\.colorScheme, .dark)
    }

    private var separator: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(width: 1, height: 16)
    }

    private var indexText: String {
        let total = state.displayItems.count
        let index = (state.currentViewerIndex ?? 0) + 1
        return "\(index) / \(total)"
    }

    // MARK: - 快捷键

    private func installMonitor() {
        monitor.onClose = { state.closeViewer() }
        monitor.onNext = { state.showNext() }
        monitor.onPrevious = { state.showPrevious() }
        monitor.onTogglePlay = { model.togglePlayPause() }
        monitor.onZoomIn = { model.zoomIn() }
        monitor.onZoomOut = { model.zoomOut() }
        monitor.onFit = { model.resetToFit() }
        monitor.onActualSize = { model.toggleActualSize() }
        monitor.onFullScreen = { WindowHelper.toggleFullScreen() }
        monitor.onToggleThumbnailStrip = { toggleThumbnailStrip() }
        monitor.onToggleInfo = { toggleInfoPanel() }
        monitor.onDelete = { state.deleteFromContext() }
        monitor.isPointerOverPanel = { pointerState.isOverPanel }
        monitor.isPopoverOpen = { model.isLayoutPickerPresented }
        monitor.onScrollZoom = { delta in
            guard !model.isVideo else { return }
            model.applyZoomDelta(delta)
            model.revealControls()
        }
        monitor.onSwipe = { backwards in
            if backwards {
                state.showPrevious()
            } else {
                state.showNext()
            }
        }
        // 记下查看器所在的窗口：sheet（排版面板）里的事件不属于它，要放行。
        monitor.viewerWindow = NSApp.keyWindow ?? NSApp.mainWindow
        monitor.start()
    }
}

/// 记录鼠标是否停在侧栏上（引用类型，避免闭包捕获到过期状态）。
private final class ViewerPointerState {
    var isOverPanel = false
}

/// 顶部条上的小圆按钮（缩略图列表 / 图片信息）。
private struct PanelToggleButton: View {
    let systemName: String
    let isOn: Bool
    let help: String
    let action: () -> Void
    @Environment(\.viewerTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Text.primaryEmphasis)
                .foregroundStyle(isOn ? theme.active : theme.inactive)
                .frame(width: 26, height: 26)
                .background(isOn ? theme.circleActive : theme.circle, in: Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// 视频播放舞台。
///
/// 使用 AppKit 的 AVPlayerView（macOS 原生播放器控件：播放/暂停、进度、时间、音量、
/// 全屏、画中画）。不使用 SwiftUI 的 VideoPlayer，因为该 SwiftUI 覆盖层
/// 在非 Xcode 工程（SPM 打包）的 App 里会因类型元数据缺失直接崩溃。
struct VideoStageView: View {
    let item: MediaItem
    @ObservedObject var model: ViewerModel
    @Environment(\.viewerTheme) private var theme

    var body: some View {
        Group {
            if let player = model.videoPlayer {
                NativePlayerView(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 48)
                    .padding(.top, 56)
                    .padding(.bottom, 76)
            } else if model.videoFailed {
                VStack(spacing: 10) {
                    Image(systemName: "video.slash")
                        .font(DS.Text.illustration)
                    Text("这个视频格式无法播放")
                        .font(DS.Text.primary)
                    Text(item.fileName)
                        .font(DS.Text.secondary)
                        .foregroundStyle(theme.inactive)
                }
                .foregroundStyle(theme.primary)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(theme.secondary)
            }
        }
    }
}

/// AVPlayerView 的 SwiftUI 包装。
struct NativePlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.updatesNowPlayingInfoCenter = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }
}
