import SwiftUI
import PhotoBrowserCore

/// 空格快速查看：不离开网格，浮层里瞄一眼大图。
///
/// 和查看器的分工，说清楚了才有存在意义：
///
/// | | 空格浮层 | 双击 / 回车 → 查看器 |
/// | --- | --- | --- |
/// | 用途 | 连拍里快速过一遍 | 认真看这一张 |
/// | 能做什么 | ←→↑↓ 翻下一张 | 缩放、平移、EXIF 面板、缩略图条 |
/// | 会改变什么 | **什么都不改** | 退出后选中停在这张 |
///
/// 之所以要「什么都不改」，是因为挑片时最常见的动作是「这张糊没糊」——
/// 那种一眼的事不该改掉你原本的选中，也不该把你带进另一个界面。
/// 决定要看细节时按回车，浮层会升格成查看器。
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
                    if let position = state.quickLookPosition {
                        Text("\(position.number) / \(position.total)")
                            .font(DS.Text.captionNumber)
                            .foregroundStyle(theme.secondary)
                    }
                    Text(item.kind.isVideo ? "回车看视频 · ←→ 翻页 · ⎋ 关闭" : "回车进查看器 · ←→ 翻页 · ⎋ 关闭")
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
