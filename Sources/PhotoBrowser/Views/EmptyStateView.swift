import SwiftUI

/// 首次启动的空状态：大面积留白 + 一个主要操作。
struct EmptyStateView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(DS.Text.illustration)
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 6)

                Text("把文件夹拖到这里")
                    .font(DS.Text.display)

                Text("支持 JPG、PNG、HEIC、RAW 和常见视频格式")
                    .font(DS.Text.primary)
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
                        // 上次可能是好几个文件夹的工作区。
                        Text(state.recentWorkspaceCount > 1
                             ? "继续上次工作区（\(state.recentWorkspaceCount) 个文件夹）"
                             : "继续上次：\(name)")
                            .font(DS.Text.primary)
                    }
                    .buttonStyle(.link)
                    .padding(.top, 2)
                }

                // 还没打开工作区，也可以直接整理一个文件夹 ——
                // 「把一堆导出的文件放一起分好类」是不需要先建立工作区的。
                Button {
                    state.openOrganizer()
                } label: {
                    Text("或者整理一个文件夹…")
                        .font(DS.Text.primary)
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }

            Spacer()

            VStack(spacing: 10) {
                // 外观得在这里也能设：顶栏那个 ••• 菜单是「有文件夹」才出现的，
                // 空状态下总不能逼用户先随便开个文件夹再回来调。
                AppearancePicker(state: state)

                Text("⌘O 选择文件夹 · 扫描过程不会阻塞浏览")
                    .font(DS.Text.secondary)
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

}

/// 全局外观的小开关。空状态、空文件夹、读取失败这几个「没有顶栏 ••• 菜单」的界面都要有它 ——
/// 不然还没打开文件夹的时候，外观根本没地方设。
struct AppearancePicker: View {
    @ObservedObject var state: AppState

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Text("外观")
                .font(DS.Text.secondary)
                .foregroundStyle(.tertiary)

            Picker("外观", selection: $state.appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Image(systemName: mode.symbol)
                        .help(mode.title)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 132)
        }
    }
}
