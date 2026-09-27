import SwiftUI
import PhotoBrowserCore

/// 瀑布流中的单张照片 / 视频缩略图。
struct PhotoCell: View {
    let item: MediaItem
    let width: CGFloat
    let height: CGFloat
    var isSelected: Bool = false
    var onDelete: () -> Void = {}
    var onReveal: () -> Void = {}
    var onToggleSelection: () -> Void = {}

    @State private var image: CGImage?
    @State private var failed = false
    @State private var hovering = false

    var body: some View {
        ZStack {
            placeholder

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(item.rawAspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.opacity(0.03))
            } else if failed {
                failureBadge
            } else {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            }

            hoverOverlay
            topControls
            selectionBadge

            if item.kind.isVideo {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        VideoBadge(item: item)
                    }
                }
                .padding(6)
                .opacity(hovering ? 0 : 1)
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor
                        : Color.black.opacity(hovering ? 0.10 : 0.05),
                    lineWidth: isSelected ? 3 : 0.5))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: image == nil)
        .animation(.easeInOut(duration: 0.15), value: hovering)
        .animation(.easeInOut(duration: 0.12), value: isSelected)
        .task(id: item.id) {
            await load()
        }
        .contextMenu {
            Button("在访达中显示") { onReveal() }
            Divider()
            Button("移到废纸篓") { onDelete() }
        }
        .help(item.fileName)
    }

    private var placeholder: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.05))
    }

    private var failureBadge: some View {
        VStack(spacing: 6) {
            Image(systemName: item.kind.isVideo ? "video.slash" : "photo.badge.exclamationmark")
                .font(.system(size: 16))
            Text(item.fileName)
                .font(.system(size: 10))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(8)
    }

    @ViewBuilder
    private var hoverOverlay: some View {
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0), .black.opacity(0.42)],
                startPoint: .center,
                endPoint: .bottom)

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 6) {
                    Text(item.fileName)
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
            }
            .padding(8)
        }
        .opacity(hovering ? 1 : 0)
        .allowsHitTesting(false)
    }

    /// 右上角：RAW 角标 + hover 时出现的删除按钮。
    /// 单独一层，因为悬停浮层是 `allowsHitTesting(false)` 的，按钮放进去点不到。
    private var topControls: some View {
        VStack {
            HStack(spacing: 6) {
                Spacer()
                if item.kind == .raw {
                    Text("RAW")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .opacity(hovering ? 1 : 0)
                }
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("移到废纸篓")
            }
            Spacer()
        }
        .padding(8)
    }

    /// 左上角的选择圈：悬停时先露出空心圈，点一下即选中；选中后变成实心对勾。
    /// 这样「多选」不再只靠 ⌘ 点击这种没提示的隐藏操作。
    @ViewBuilder
    private var selectionBadge: some View {
        if isSelected || hovering {
            VStack {
                HStack {
                    Button(action: onToggleSelection) {
                        ZStack {
                            Circle()
                                .fill(isSelected ? Color.accentColor : Color.black.opacity(0.28))
                                .frame(width: 18, height: 18)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            } else {
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.95), lineWidth: 1.6)
                                    .frame(width: 18, height: 18)
                            }
                        }
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .help(isSelected ? "取消选择" : "选中（可多选，然后排版或移到废纸篓）")
                    Spacer()
                }
                Spacer()
            }
            .padding(6)
        }
    }

    private func load() async {
        if let cached = ThumbnailProvider.shared.cachedThumbnail(for: item.url, maxPixelSize: width * 2) {
            image = cached
            return
        }
        let loaded = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: width * 2)
        guard !Task.isCancelled else { return }
        if let loaded {
            image = loaded
        } else {
            failed = true
        }
    }
}
