import SwiftUI
import AVKit
import PhotoBrowserCore

/// 查看器状态：缩放、平移、图像加载与视频播放。
@MainActor
final class ViewerModel: ObservableObject {

    static let maxZoom: CGFloat = 8

    @Published private(set) var image: CGImage?
    @Published private(set) var isLoading = false
    @Published private(set) var loadFailed = false
    @Published private(set) var videoFailed = false
    @Published private(set) var videoPlayer: AVPlayer?
    @Published private(set) var fitScale: CGFloat = 1
    @Published private(set) var itemID: String = ""
    @Published private(set) var isVideo = false
    /// 当前这张的完整信息（EXIF / 视频属性），按需读取。
    @Published private(set) var details: MediaDetails?
    @Published var zoom: CGFloat = 1
    @Published var offset: CGSize = .zero
    @Published var showControls = true
    /// 顶栏「排版」浮层是否开着。放在 model 上而不是 View 的 `@State`：
    /// 键盘监听器要读它，而 popover 不抢键盘焦点，按键照样发到主窗口 ——
    /// 不挡住的话，空格会在浮层后面把查看器关掉。
    @Published var isLayoutPickerPresented = false

    private var imagePixelSize: CGSize = .zero
    private var viewportSize: CGSize = .zero
    private var loadTask: Task<Void, Never>?
    private var controlsTask: Task<Void, Never>?
    private var detailsTask: Task<Void, Never>?
    private var detailsCache: [String: MediaDetails] = [:]

    // MARK: - 生命周期

    func prepare(for item: MediaItem) {
        itemID = item.id
        isVideo = item.kind.isVideo
        zoom = 1
        offset = .zero
        revealControls()
        stopVideo()
        loadDetails(for: item)

        if isVideo {
            image = nil
            isLoading = false
            loadFailed = false
            videoFailed = item.metadataResolved && !item.isPlayable
            if !videoFailed {
                let player = AVPlayer(url: item.url)
                player.actionAtItemEnd = .pause
                videoPlayer = player
            }
            return
        }

        videoFailed = false
        let cached = ImageLoader.cachedImage(url: item.url)
        if let cached {
            apply(image: cached)
            return
        }

        image = nil
        loadFailed = false
        isLoading = true
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let loaded = await ImageLoader.loadImage(url: item.url)
            guard let self, !Task.isCancelled, self.itemID == item.id else { return }
            self.isLoading = false
            if let loaded {
                self.apply(image: loaded)
            } else {
                self.image = nil
                self.loadFailed = true
            }
        }
    }

    // MARK: - 元数据（按需读取 + 最近若干张缓存）

    private func loadDetails(for item: MediaItem) {
        if let cached = detailsCache[item.id] {
            details = cached
            return
        }
        details = nil
        detailsTask?.cancel()
        detailsTask = Task { [weak self] in
            let loaded = await MediaMetadataReader.loadDetails(
                url: item.url,
                kind: item.kind,
                fileSize: item.fileSize,
                fileDate: item.fileDate)
            guard let self, !Task.isCancelled, self.itemID == item.id else { return }
            if self.detailsCache.count >= 40 { self.detailsCache.removeAll() }
            self.detailsCache[item.id] = loaded
            self.details = loaded
        }
    }

    private func apply(image: CGImage) {
        self.image = image
        imagePixelSize = CGSize(width: image.width, height: image.height)
        isLoading = false
        loadFailed = false
        recomputeFit()
    }

    func updateViewport(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        guard abs(size.width - viewportSize.width) > 0.5 || abs(size.height - viewportSize.height) > 0.5 else {
            return
        }
        viewportSize = size
        recomputeFit()
    }

    func stopVideo() {
        videoPlayer?.pause()
        videoPlayer?.replaceCurrentItem(with: nil)
        videoPlayer = nil
    }

    // MARK: - 缩放

    var displayedSize: CGSize {
        guard imagePixelSize.width > 0 else { return .zero }
        return CGSize(
            width: imagePixelSize.width * fitScale * zoom,
            height: imagePixelSize.height * fitScale * zoom)
    }

    var canPan: Bool {
        let displayed = displayedSize
        return displayed.width > viewportSize.width + 1 || displayed.height > viewportSize.height + 1
    }

    var isAtFit: Bool { zoom <= 1.001 }

    var isAtActualSize: Bool {
        abs(fitScale * zoom - 1) < 0.02
    }

    var zoomLabel: String {
        if isAtFit { return "适应窗口" }
        let percent = Int((fitScale * zoom * 100).rounded())
        return "\(percent)%"
    }

    func setZoom(_ value: CGFloat) {
        let clamped = min(max(value, 1), Self.maxZoom)
        guard abs(clamped - zoom) > 0.0001 else { return }
        zoom = clamped
        clampOffset()
    }

    func setOffset(_ value: CGSize, clamp: Bool = true) {
        offset = value
        if clamp { clampOffset() }
    }

    func zoomIn() { setZoom(zoom * 1.25) }

    func zoomOut() { setZoom(zoom / 1.25) }

    func applyZoomDelta(_ delta: CGFloat) {
        guard delta.isFinite else { return }
        setZoom(zoom * exp(delta))
    }

    func resetToFit() {
        zoom = 1
        offset = .zero
        revealControls()
    }

    func toggleActualSize() {
        if isAtActualSize {
            resetToFit()
        } else {
            setZoom(1 / max(fitScale, 0.01))
            offset = .zero
        }
        revealControls()
    }

    private func recomputeFit() {
        guard imagePixelSize.width > 0, imagePixelSize.height > 0,
              viewportSize.width > 0, viewportSize.height > 0 else {
            fitScale = 1
            return
        }
        let scale = min(
            viewportSize.width / imagePixelSize.width,
            viewportSize.height / imagePixelSize.height)
        fitScale = min(max(scale, 0.01), 1)
        clampOffset()
    }

    private func clampOffset() {
        let displayed = displayedSize
        let maxX = max(0, (displayed.width - viewportSize.width) / 2)
        let maxY = max(0, (displayed.height - viewportSize.height) / 2)
        offset = CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY))
    }

    // MARK: - 视频

    func togglePlayPause() {
        guard let player = videoPlayer else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
        revealControls()
    }

    // MARK: - 控制条

    func revealControls() {
        showControls = true
        controlsTask?.cancel()
        controlsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard let self, !Task.isCancelled else { return }
            self.showControls = false
        }
    }

    func hideControls() {
        controlsTask?.cancel()
        showControls = false
    }
}
