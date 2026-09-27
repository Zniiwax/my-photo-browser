import SwiftUI

/// 首次启动的空状态：大面积留白 + 一个主要操作。
struct EmptyStateView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 46, weight: .ultraLight))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 6)

                Text("把文件夹拖到这里")
                    .font(.system(size: 17, weight: .medium))

                Text("支持 JPG、PNG、HEIC、RAW 和常见视频格式")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                Button {
                    state.chooseFolder()
                } label: {
                    Text("选择文件夹…")
                        .frame(minWidth: 104)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 8)

                if state.recentFolderAvailable, let name = state.recentFolderName {
                    Button {
                        state.openRecentFolder()
                    } label: {
                        Text("继续上次：\(name)")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.link)
                    .padding(.top, 2)
                }
            }

            Spacer()

            Text("⌘O 选择文件夹 · 扫描过程不会阻塞浏览")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
