import SwiftUI
import PhotoBrowserCore

/// 瀑布流中的单张照片 / 视频缩略图。
struct PhotoCell: View {
    let item: MediaItem
    let width: CGFloat
    let height: CGFloat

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
                .strokeBorder(Color.black.opacity(hovering ? 0.10 : 0.05), lineWidth: 0.5))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.18), value: image == nil)
        .animation(.easeInOut(duration: 0.15), value: hovering)
        .task(id: item.id) {
            await load()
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
                HStack {
                    Spacer()
                    if item.kind == .raw {
                        Text("RAW")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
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
