import SwiftUI
import PhotoBrowserCore

/// 查看器左侧的纵向缩略图列：按当前顺序排列，当前项高亮，
/// 点击即可切换，用 ←/→ 浏览时自动跟随滚动。
struct ViewerThumbnailStrip: View {
    let items: [MediaItem]
    let currentID: String?
    let onSelect: (String) -> Void
    @Environment(\.viewerTheme) private var theme

    static let width: CGFloat = 152
    private static let rowHeight: CGFloat = 88

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(items) { item in
                        ViewerThumbnailRow(
                            item: item,
                            isCurrent: item.id == currentID,
                            height: Self.rowHeight)
                        .id(item.id)
                        .onTapGesture { onSelect(item.id) }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
            }
            .onAppear {
                if let currentID { proxy.scrollTo(currentID, anchor: .center) }
            }
            .onChange(of: currentID) { _, newValue in
                guard let newValue else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .frame(width: Self.width)
        .background(theme.strip)
    }
}

private struct ViewerThumbnailRow: View {
    let item: MediaItem
    let isCurrent: Bool
    let height: CGFloat

    @State private var image: CGImage?
    @State private var hovering = false
    @Environment(\.viewerTheme) private var theme

    var body: some View {
        ZStack {
            Rectangle().fill(theme.circle)

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: item.kind.isVideo ? "video" : "photo")
                    .font(DS.Text.icon)
                    .foregroundStyle(theme.faint)
            }

            if item.kind.isVideo {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        VideoBadge(item: item)
                    }
                }
                .padding(5)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .strokeBorder(
                    isCurrent ? Color.accentColor : (hovering ? theme.circleActive : theme.circle),
                    lineWidth: isCurrent ? 2 : 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .opacity(isCurrent || hovering ? 1 : 0.72)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .task(id: item.id) {
            image = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: 256)
        }
        .help(item.fileName)
    }
}
