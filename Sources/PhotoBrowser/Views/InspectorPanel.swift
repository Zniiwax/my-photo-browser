import SwiftUI
import PhotoBrowserCore

/// 右侧检视器：选中哪张，这里就显示那张的完整信息。
///
/// 为什么要有它：详细参数原来只有「点开大图」才看得到，于是「挑片」这件事被迫在
/// 网格和大图之间来回跳。现在选中哪张右边就跟着换，单击 → 看参数 → 单击下一张，
/// 全程不用离开网格。
///
/// 和查看器的信息栏共用 `MediaDetails`，但两边排版不同：查看器是沉浸式大图旁的
/// 深色栏，这里是明亮的工作台。
struct InspectorPanel: View {
    @ObservedObject var state: AppState

    static let width: CGFloat = 272

    var body: some View {
        VStack(spacing: 0) {
            if let item = state.focusedItem {
                content(for: item)
            } else {
                placeholder
            }
        }
        .frame(width: Self.width)
        .background(DS.Surface.panel)
        // 换一张就重新读（AppState 里有缓存，来回点不会重复解析）。
        .task(id: state.focusedItem?.id) { state.loadInspectorDetails() }
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "sidebar.right")
                .font(DS.Text.illustration)
                .foregroundStyle(.tertiary)
            Text("点一张看信息")
                .font(DS.Text.primaryEmphasis)
            Text("单击缩略图，这里会显示它的尺寸、拍摄参数和位置。")
                .font(DS.Text.secondary)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 190)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func content(for item: MediaItem) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                thumbnail(for: item)
                titleBlock(for: item)
                ratingRow(for: item)

                if let summary = state.inspectorDetails?.summaryText {
                    Text(summary)
                        .font(DS.Text.secondary)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(section.title)
                            .font(DS.Text.captionEmphasis)
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                            .tracking(0.6)
                        ForEach(section.rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(row.label)
                                    .font(DS.Text.secondary)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 62, alignment: .leading)
                                Text(row.value)
                                    .font(DS.Text.primaryNumber)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }

                if state.inspectorDetails == nil {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                        Text("正在读取元数据…")
                            .font(DS.Text.secondary)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func thumbnail(for item: MediaItem) -> some View {
        StudioThumbnail(url: item.url, maxPixelSize: 512)
            .frame(height: 132)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
                    .stroke(DS.Surface.hairline, lineWidth: 0.5))
    }

    private func titleBlock(for item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.fileName)
                .font(DS.Text.primaryEmphasis)
                .lineLimit(3)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Text(item.kind.badgeText.isEmpty ? "照片" : item.kind.badgeText)
                if state.selectedIDs.count > 1 {
                    Text("· 已选 \(state.selectedIDs.count) 项")
                }
            }
            .font(DS.Text.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// 评分与旗标。鼠标党的入口 —— 键盘党用 0–5 / P / X。
    private func ratingRow(for item: MediaItem) -> some View {
        let rating = state.rating(for: item.id)
        let flag = state.flag(for: item.id)
        return HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { index in
                    Button {
                        // 再点同一档 = 取消（和 Lightroom 一致）
                        state.selectOnlyForRating(item.id)
                        state.setRating(index == rating ? 0 : index)
                    } label: {
                        Image(systemName: index <= rating ? "star.fill" : "star")
                            .font(.system(size: 13))
                            .foregroundStyle(index <= rating ? Color.yellow : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("\(index) 星")
                }
            }

            Spacer(minLength: 0)

            Button {
                state.selectOnlyForRating(item.id)
                state.setFlag(flag == .pick ? .none : .pick)
            } label: {
                Image(systemName: flag == .pick ? "flag.fill" : "flag")
                    .font(DS.Text.icon)
                    .foregroundStyle(flag == .pick ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("保留（P）")

            Button {
                state.selectOnlyForRating(item.id)
                state.setFlag(flag == .reject ? .none : .reject)
            } label: {
                Image(systemName: flag == .reject ? "flag.slash.fill" : "flag.slash")
                    .font(DS.Text.icon)
                    .foregroundStyle(flag == .reject ? Color.red : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("淘汰（X）")
        }
        .padding(.vertical, 2)
    }

    // MARK: - 信息行

    private struct Row: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private struct Section: Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    /// 有字段才出行 —— 缺的不摆占位，否则「—」会比信息本身还多。
    private var sections: [Section] {
        guard let details = state.inspectorDetails else { return [] }

        var result: [Section] = []

        var file: [Row] = []
        if let dimensions = details.dimensionsText { file.append(Row(label: "尺寸", value: dimensions)) }
        if let ratio = details.aspectRatioText { file.append(Row(label: "比例", value: ratio)) }
        file.append(Row(label: "大小", value: details.fileSizeText))
        if let date = details.captureDate ?? details.fileDate {
            file.append(Row(label: "时间", value: Self.dateFormatter.string(from: date)))
        }
        result.append(Section(title: "文件", rows: file))

        if details.kind.isVideo {
            var video: [Row] = []
            if let text = details.durationText { video.append(Row(label: "时长", value: text)) }
            if let text = details.frameRateText { video.append(Row(label: "帧率", value: text)) }
            if let codec = details.codec { video.append(Row(label: "编码", value: codec)) }
            if let channels = details.audioChannels {
                video.append(Row(label: "声道", value: "\(channels)"))
            }
            if !video.isEmpty { result.append(Section(title: "视频", rows: video)) }
        }

        var camera: [Row] = []
        if let text = details.cameraText { camera.append(Row(label: "机型", value: text)) }
        if let lens = details.lensModel, !lens.isEmpty { camera.append(Row(label: "镜头", value: lens)) }
        if !camera.isEmpty { result.append(Section(title: "相机", rows: camera)) }

        var exposure: [Row] = []
        if let text = details.focalText { exposure.append(Row(label: "焦距", value: text)) }
        if let text = details.apertureText { exposure.append(Row(label: "光圈", value: text)) }
        if let text = details.exposureText { exposure.append(Row(label: "快门", value: text)) }
        if let text = details.isoText { exposure.append(Row(label: "感光度", value: text)) }
        if let text = details.exposureBiasText { exposure.append(Row(label: "曝光补偿", value: text)) }
        if let mode = details.meteringMode { exposure.append(Row(label: "测光", value: mode)) }
        if let flash = details.flash { exposure.append(Row(label: "闪光灯", value: flash)) }
        if let wb = details.whiteBalance { exposure.append(Row(label: "白平衡", value: wb)) }
        if !exposure.isEmpty { result.append(Section(title: "曝光", rows: exposure)) }

        var location: [Row] = []
        if let text = details.coordinatesText { location.append(Row(label: "坐标", value: text)) }
        if let text = details.altitudeText { location.append(Row(label: "海拔", value: text)) }
        if !location.isEmpty { result.append(Section(title: "位置", rows: location)) }

        var other: [Row] = []
        if let space = details.colorSpace { other.append(Row(label: "色彩空间", value: space)) }
        if let software = details.software { other.append(Row(label: "软件", value: software)) }
        if !other.isEmpty { result.append(Section(title: "其它", rows: other)) }

        return result
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
