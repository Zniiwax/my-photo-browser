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

    static let width: CGFloat = 284
    /// 栏内左右留白。14 太贴边（文字像顶着边框），18 才有一条像样的边距。
    static let horizontalPadding: CGFloat = 18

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
        .task(id: state.focusedItem?.id) {
            if let id = state.focusedItem?.id { state.requestRecord(for: id) }
            state.loadInspectorDetails()
        }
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
        ScrollerFitted {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    thumbnail(for: item)
                        // 预览带到文件名之间再单独多让一点：这一处最容易显得「文字顶着图」。
                        .padding(.bottom, 6)
                    titleBlock(for: item)
                    ratingRow(for: item)

                    findSimilarRow(for: item)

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
                                        // 只给标签留够宽度就好：留太宽，值那一列会飘到中间去，
                                        // 整栏看着就散。
                                        .frame(width: 54, alignment: .leading)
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
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 缩略图：按照片自己的比例缩放后居中，外面**不套方块**。
    ///
    /// 这一处反复改过，把结论记下来：
    /// - 「固定高度 + 填充」会把竖幅照片裁掉上下两头，挑片时看不全构图；
    /// - 给图套一层底色方块（预览带）反而更糟：方块本身就是一条可见的边，
    ///   文字紧贴着它，看起来像被框住、被压扁；
    /// - 只按比例出图 + 左对齐也不行，图会贴着左边、右边空一大块。
    /// 所以：**按比例、居中、不套框**，只在上下留出固定高度，翻页时下面的内容不会跳。
    private func thumbnail(for item: MediaItem) -> some View {
        // 常显滚动条会占掉一条宽度（见 ScrollerFit.swift），这一栏真正能用的宽度要把它扣掉，
        // 否则缩略图会宽出 15pt，右边缘被裁掉。
        let available = Self.width - ScrollerMetrics.reservedWidth - Self.horizontalPadding * 2
        let maxHeight: CGFloat = 150
        let aspect = min(max(item.layoutAspectRatio, 0.4), 3.0)
        var width = available
        var height = width / aspect
        if height > maxHeight {
            height = maxHeight
            width = height * aspect
        }

        return StudioThumbnail(url: item.url, maxPixelSize: 512)
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.panel, style: .continuous)
                    .stroke(DS.Surface.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
            .onTapGesture { state.openViewer(itemID: item.id) }
            .help("点开看大图")
            // 固定高度占位（图本身居中）：宽度和高度随照片比例变，但这一段的高度恒定。
            .frame(height: maxHeight)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private func titleBlock(for item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.fileName)
                .font(DS.Text.primaryEmphasis)
                .lineLimit(2)
                .truncationMode(.middle)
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
    ///
    /// 收成**一条**控制带：之前星号和旗标分居两端、中间空一大块，看着像两组不相干的东西。
    /// 「找相似」：以这一张为锚点，把网格筛成"最像的 N 张"。
    ///
    /// 放在检视器里而不是塞进搜索框：相似搜索必须有一张**起点照片**，
    /// 而搜索框是「从无到有」的入口 —— 两者不是一回事（也就没法写成搜索语法）。
    private func findSimilarRow(for item: MediaItem) -> some View {
        let isAnchor = state.similarAnchor?.id == item.id
        return HStack(spacing: 8) {
            Button {
                if isAnchor {
                    state.clearSimilar()
                } else {
                    state.findSimilar(to: item)
                }
            } label: {
                Label(isAnchor ? "正在按这张找相似" : "找相似",
                      systemImage: isAnchor ? "checkmark.circle.fill" : "square.on.square")
                    .font(DS.Text.primary)
            }
            .buttonStyle(.plain)
            .foregroundStyle(isAnchor ? Color.accentColor : Color.primary)
            .help(isAnchor
                  ? "点一下退出「找相似」"
                  : "把网格筛成和这一张最像的 \(AppState.similarLimit) 张（需要先跑过内容分析）")

            Spacer(minLength: 0)

            if isAnchor {
                Text("\(state.similarOtherCount) 张像它")
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func ratingRow(for item: MediaItem) -> some View {
        let rating = state.rating(for: item.id)
        let flag = state.flag(for: item.id)
        return HStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { index in
                    Button {
                        // 再点同一档 = 取消（和 Lightroom 一致）
                        state.selectOnlyForRating(item.id)
                        state.setRating(index == rating ? 0 : index)
                    } label: {
                        Image(systemName: index <= rating ? "star.fill" : "star")
                            .font(.system(size: 11))
                            .foregroundStyle(index <= rating ? Color.yellow : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("\(index) 星")
                }
            }

            Divider().frame(height: 12)

            Button {
                state.selectOnlyForRating(item.id)
                state.setFlag(flag == .pick ? .none : .pick)
            } label: {
                Image(systemName: flag == .pick ? "flag.fill" : "flag")
                    .font(.system(size: 11))
                    .foregroundStyle(flag == .pick ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("保留（P）")

            Button {
                state.selectOnlyForRating(item.id)
                state.setFlag(flag == .reject ? .none : .reject)
            } label: {
                Image(systemName: flag == .reject ? "flag.slash.fill" : "flag.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(flag == .reject ? Color.red : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("淘汰（X）")

            Spacer(minLength: 0)
        }
        // 不加底色条：套上底色就多出一条可见的边，紧挨着的文字看着像被框住。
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
