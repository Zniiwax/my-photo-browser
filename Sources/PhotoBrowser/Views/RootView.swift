import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HeaderBar(state: state)
                Divider().opacity(0.6)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let item = state.currentViewerItem {
                ViewerView(state: state, item: item)
                    .transition(.opacity)
                    .zIndex(1)
            }

            bannerLayer
        }
        .frame(minWidth: 660, minHeight: 480)
        .background(WindowConfigurator())
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $state.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if state.isDropTargeted {
                dropHighlight
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state.isDropTargeted)
        .animation(.easeInOut(duration: 0.2), value: state.currentViewerItem?.id)
        .onAppear {
            state.onAppear()
        }
        .sheet(item: $state.layoutStudio) { request in
            LayoutStudioView(state: state, request: request)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .empty:
            EmptyStateView(state: state)
        case .scanning, .gallery:
            // 保持同一个分支，避免扫描结束切到 .gallery 时照片墙被重建。
            if state.displayItems.isEmpty && state.isScanning {
                ScanningPlaceholderView()
            } else {
                GalleryView(state: state)
            }
        case .emptyFolder:
            MessageStateView(
                state: state,
                symbol: "photo.on.rectangle",
                title: "没有找到支持的照片或视频",
                message: "可以尝试选择包含 JPG、HEIC、RAW 或视频的文件夹。",
                primaryTitle: "重新选择文件夹",
                primaryAction: { state.chooseFolder() })
        case .failed(let message):
            MessageStateView(
                state: state,
                symbol: "exclamationmark.triangle",
                title: "无法读取这个文件夹",
                message: message,
                primaryTitle: "重新选择文件夹",
                primaryAction: { state.chooseFolder() })
        }
    }

    @ViewBuilder
    private var bannerLayer: some View {
        if let banner = state.banner {
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Text(banner.text)
                        .font(DS.Text.primary)
                        .lineLimit(2)
                    if let actionTitle = banner.actionTitle {
                        Button(actionTitle) {
                            banner.action?()
                            state.dismissBanner()
                        }
                        .buttonStyle(.link)
                        .font(DS.Text.primaryEmphasis)
                    }
                    Button {
                        state.dismissBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(DS.Text.captionEmphasis)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Surface.hairline))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 26)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .allowsHitTesting(true)
        }
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 3)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.large, style: .continuous)
                    .fill(Color.accentColor.opacity(0.06)))
            .overlay(alignment: .top) {
                Text("松开以打开这个文件夹（会替换当前文件夹）")
                    .font(DS.Text.primaryEmphasis)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 70)
            }
            .padding(6)
            .allowsHitTesting(false)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let boxes = providers.map(ItemProviderBox.init(provider:))
        Task { @MainActor in
            for box in boxes {
                if let url = await DropResolver.folderURL(from: box) {
                    state.openFolder(url)
                    return
                }
            }
            state.showBanner("请拖入一个文件夹。")
        }
        return true
    }
}

/// 正在扫描、但还没有可显示照片时的轻量占位。
struct ScanningPlaceholderView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("正在读取文件夹…")
                .font(DS.Text.primary)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 空文件夹 / 无权限等通用信息页。
struct MessageStateView: View {
    @ObservedObject var state: AppState
    let symbol: String
    let title: String
    let message: String
    let primaryTitle: String
    let primaryAction: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(DS.Text.illustration)
                    .foregroundStyle(.tertiary)
                Text(title)
                    .font(DS.Text.title)
                Text(message)
                    .font(DS.Text.primary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
            Spacer()

            AppearancePicker(state: state)
                .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
