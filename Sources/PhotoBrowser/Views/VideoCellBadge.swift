import SwiftUI
import PhotoBrowserCore

/// 视频缩略图上的常驻小标识（播放图标 + 时长）。
struct VideoBadge: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "play.fill")
                .font(.system(size: 8))
            if let duration = item.durationText {
                Text(duration)
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Color.black.opacity(0.45), in: Capsule())
    }
}
