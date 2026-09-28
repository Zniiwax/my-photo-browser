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
        VStack(alignment: .leading, spacing: 5) {
            thumbnail
            caption
        }
        .frame(width: width, height: height, alignment: .top)
        .help(item.fileName)
    }

    /// 缩略图本体：选中圈、删除按钮、RAW 角标、视频角标都压在这一层上。
    private var thumbnail: some View {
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
        .frame(width: width, height: max(1, height - Self.captionHeight))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor
                        : Color.black.opacity(hovering ? 0.10 : 0.05),
                    lineWidth: isSelected ? 3 : 0.5))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: image == nil)
        .animation(.easeInOut(duration: 0.15), value: hovering)
        // 选中圈不要淡入：悬停那个圈是立刻出现的，选中再花 120ms 淡进来，
        // 两下一对比就显得「点了没反应」。挑片是高频动作，这里要「啪」地出来。
        .animation(nil, value: isSelected)
        .task(id: item.id) {
            await load()
        }
        .contextMenu {
            Button("在访达中显示") { onReveal() }
            Divider()
            Button("移到废纸篓") { onDelete() }
        }
    }

    /// 格子下面两行：文件名 + `分辨率 · 大小`。
    /// 参考 Lightroom 那种做法 —— 常驻显示，不用悬停去猜是哪张。
    private var caption: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(item.fileName)
                .font(DS.Text.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if let meta = item.captionMetaText {
                Text(meta)
                    .font(DS.Text.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    /// 说明区的高度，必须和布局引擎里留的那份一致。
    private static let captionHeight = MasonryLayoutEngine.captionHeight

    private var placeholder: some View {
        Rectangle()
            .fill(DS.Surface.card)
    }

    private var failureBadge: some View {
        VStack(spacing: 6) {
            Image(systemName: item.kind.isVideo ? "video.slash" : "photo.badge.exclamationmark")
                .font(DS.Text.iconLarge)
            Text(item.fileName)
                .font(DS.Text.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(8)
    }

    /// 右上角：RAW 角标 + hover 时出现的删除按钮。
    /// 单独一层，因为悬停浮层是 `allowsHitTesting(false)` 的，按钮放进去点不到。
    private var topControls: some View {
        VStack {
            HStack(spacing: 6) {
                Spacer()
                if item.kind == .raw {
                    Text("RAW")
                        .font(DS.Text.glyph)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                        .opacity(hovering ? 1 : 0)
                }
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(DS.Text.captionEmphasis)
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
                                    .font(DS.Text.captionEmphasis)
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
