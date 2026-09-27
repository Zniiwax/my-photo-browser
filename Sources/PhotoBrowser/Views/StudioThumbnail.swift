import SwiftUI
import CoreGraphics
import PhotoBrowserCore

/// 排版面板里用的小缩略图。
struct StudioThumbnail: View {
    let url: URL
    var maxPixelSize: CGFloat = 128

    @State private var image: CGImage?

    var body: some View {
        // 用 overlay 而不是 ZStack：ZStack 会被 aspect-fill 的图片撑开，
        // 于是只固定高度的场合（选择器的方格）图片会横向溢出、和邻居重叠。
        // Rectangle 决定尺寸，图片作为 overlay 再裁掉多余部分。
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .clipped()
            .task(id: url) {
                image = await ThumbnailProvider.shared.thumbnail(for: url, maxPixelSize: maxPixelSize)
            }
    }
}
