import SwiftUI
import PhotoBrowserCore

/// 往排版面板里加素材的小选择器：当前文件夹的照片，点一下切换。
struct LayoutMaterialPicker: View {
    let allItems: [MediaItem]
    /// 已经在素材里的，显示为已加入、不可重复添加。
    let alreadyPicked: Set<String>
    let onConfirm: ([MediaItem]) -> Void

    @State private var picked: Set<String> = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var filtered: [MediaItem] {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return allItems }
        return allItems.filter { $0.fileName.localizedCaseInsensitiveContains(keyword) }
    }

    private var pickedItems: [MediaItem] {
        // 保持图库顺序，和用户在瀑布流里看到的顺序一致。
        allItems.filter { picked.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 660, minHeight: 520)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("添加照片")
                .font(.system(size: 15, weight: .semibold))

            TextField("搜索文件名", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)

            Spacer(minLength: 8)

            Text("已选 \(picked.count) 张")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if allItems.isEmpty {
            VStack {
                Spacer()
                Text("当前文件夹里没有照片")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 92), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(filtered) { item in
                        cell(item)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cell(_ item: MediaItem) -> some View {
        let isAdded = alreadyPicked.contains(item.id)
        let isPicked = picked.contains(item.id)
        return Button {
            if isPicked { picked.remove(item.id) } else { picked.insert(item.id) }
        } label: {
            ZStack(alignment: .topTrailing) {
                StudioThumbnail(url: item.url, maxPixelSize: 192)
                    .frame(height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(
                                isPicked ? Color.accentColor : Color.black.opacity(0.08),
                                lineWidth: isPicked ? 2.5 : 0.5))

                if isAdded || isPicked {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .padding(4)
                }
            }
            .opacity(isAdded ? 0.4 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isAdded)
        .help(isAdded ? "\(item.fileName)（已在素材里）" : item.fileName)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(allItems.count == filtered.count ? "" : "筛出 \(filtered.count) / \(allItems.count) 张")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button("取消") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Button(picked.isEmpty ? "添加" : "添加 \(picked.count) 张") {
                onConfirm(pickedItems)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty)
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(.bar)
    }
}
