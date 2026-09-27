import SwiftUI
import AVKit
import PhotoBrowserCore

/// 沉浸式查看器：同一窗口内的深色图层，ESC 返回瀑布流。
struct ViewerView: View {
    @ObservedObject var state: AppState
    let item: MediaItem

    @StateObject private var model = ViewerModel()
    @State private var monitor = ViewerKeyMonitor()

    var body: some View {
        ZStack {
            Color(white: 0.06)
                .ignoresSafeArea()

            if item.kind.isVideo {
                VideoStageView(item: item, model: model)
            } else {
                ZoomableImageView(item: item, model: model)
            }

            overlay
        }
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

    // MARK: - 悬浮层

    @ViewBuilder
    private var overlay: some View {
        if model.showControls {
            VStack(spacing: 0) {
                topBar
                Spacer()
                if model.isVideo {
                    indexPill
                        .padding(.bottom, 22)
                } else {
                    controlBar
                        .padding(.bottom, 26)
                }
            }
            .transition(.opacity)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }

            Spacer(minLength: 8)

            Button {
                state.closeViewer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .help("退出查看器（ESC）")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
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
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.45), in: Capsule())
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            Text(indexText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.7))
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
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .frame(minWidth: 62)
                    .frame(height: 24)
            }
            .help("适应窗口 ↔ 100%（双击图片也可以）")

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
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .environment(\.colorScheme, .dark)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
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
        monitor.start()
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
                        .font(.system(size: 34, weight: .light))
                    Text("这个视频格式无法播放")
                        .font(.system(size: 13))
                    Text(item.fileName)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .foregroundStyle(.white.opacity(0.78))
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white.opacity(0.7))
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
