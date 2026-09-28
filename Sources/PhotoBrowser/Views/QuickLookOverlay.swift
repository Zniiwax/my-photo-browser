import SwiftUI
import PhotoBrowserCore

/// 空格快速查看：不离开网格，浮层里瞄一眼大图。
///
/// 和查看器的分工：查看器是「认真看」（左右翻、缩放、看参数），
/// 这里是「瞄一眼」—— 挑片时最常用的其实是这个，看一眼就关掉，选中和滚动位置都不变。
struct QuickLookOverlay: View {
    @ObservedObject var state: AppState
    let item: MediaItem

    @State private var image: CGImage?
    @Environment(\.viewerTheme) private var theme

    var body: some View {
        ZStack {
            theme.canvas.opacity(0.94)
                .ignoresSafeArea()

            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(28)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .padding(28)
            }

            VStack {
                Spacer()
                HStack(spacing: 10) {
                    Text(item.fileName)
                        .font(DS.Text.primaryEmphasis)
                        .foregroundStyle(theme.primary)
                        .lineLimit(1)
                    if let meta = item.captionMetaText {
                        Text(meta)
                            .font(DS.Text.captionNumber)
                            .foregroundStyle(theme.secondary)
                    }
                    Spacer(minLength: 0)
                    Text(item.kind.isVideo ? "回车看视频 · ⎋ 关闭" : "回车进查看器 · ⎋ 关闭")
                        .font(DS.Text.caption)
                        .foregroundStyle(theme.faint)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { state.closeQuickLook() }
        .task(id: item.id) {
            image = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: 2048)
        }
    }
}
