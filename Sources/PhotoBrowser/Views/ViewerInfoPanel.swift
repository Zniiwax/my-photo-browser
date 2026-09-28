import SwiftUI
import PhotoBrowserCore

/// 查看器右侧的信息栏：文件 / 相机 / 曝光 / 位置（视频则显示视频属性）。
/// 有字段才显示对应行，缺字段不摆占位。
struct ViewerInfoPanel: View {
    let item: MediaItem
    let details: MediaDetails?
    @Environment(\.viewerTheme) private var theme

    static let width: CGFloat = 296

    var body: some View {
        ScrollerFitted {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    if let summary = details?.summaryText {
                        Text(summary)
                            .font(DS.Text.primaryEmphasis)
                            .foregroundStyle(theme.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 2)
                    }

                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.title)
                                .font(DS.Text.captionEmphasis)
                                .foregroundStyle(theme.secondary)
                                .textCase(.uppercase)
                                .tracking(0.6)
                            ForEach(section.rows) { row in
                                InfoRow(label: row.label, value: row.value)
                            }
                        }
                    }

                    if details == nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small).scaleEffect(0.7)
                            Text("正在读取元数据…")
                                .font(DS.Text.secondary)
                                .foregroundStyle(theme.faint)
                        }
                        .padding(.top, 2)
                    } else if sections.isEmpty {
                        Text("这张文件没有可用的元数据")
                            .font(DS.Text.secondary)
                            .foregroundStyle(theme.faint)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                }
        }
        .frame(width: Self.width)
        .background(theme.panel)
    }

    // MARK: - 行内容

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

    private var sections: [Section] {
        var result: [Section] = []
        for section in [fileSection, videoSection, cameraSection, exposureSection, locationSection, otherSection] {
            if let section { result.append(section) }
        }
        return result
    }

    private func section(_ title: String, _ pairs: [(String, String?)]) -> Section? {
        let rows: [Row] = pairs.compactMap { pair in
            guard let value = pair.1, !value.isEmpty else { return nil }
            return Row(label: pair.0, value: value)
        }
        return rows.isEmpty ? nil : Section(title: title, rows: rows)
    }

    private var fileSection: Section? {
        section("文件", [
            ("名称", item.fileName),
            ("格式", formatText),
            ("大小", sizeText),
            ("尺寸", dimensionsText),
            ("比例", details?.aspectRatioText),
            ("拍摄时间", captureDateText),
            ("文件时间", captureDateText == nil ? fileDateText : nil)
        ])
    }

    private var videoSection: Section? {
        guard item.kind.isVideo else { return nil }
        return section("视频", [
            ("时长", details?.durationText ?? item.durationText),
            ("帧率", details?.frameRateText),
            ("编码", details?.codec),
            ("音轨", audioText)
        ])
    }

    private var cameraSection: Section? {
        guard !item.kind.isVideo else { return nil }
        return section("相机", [
            ("机型", details?.cameraText),
            ("镜头", details?.lensModel)
        ])
    }

    private var exposureSection: Section? {
        guard !item.kind.isVideo else { return nil }
        return section("曝光", [
            ("焦距", details?.focalText),
            ("光圈", details?.apertureText),
            ("快门", details?.exposureText),
            ("ISO", details?.iso.map(String.init)),
            ("曝光补偿", details?.exposureBiasText),
            ("测光", details?.meteringMode),
            ("白平衡", details?.whiteBalance),
            ("闪光灯", details?.flash)
        ])
    }

    private var locationSection: Section? {
        section("位置", [
            ("坐标", details?.coordinatesText),
            ("海拔", details?.altitudeText)
        ])
    }

    private var otherSection: Section? {
        section("其它", [
            ("色彩空间", details?.colorSpace),
            ("软件", details?.software)
        ])
    }

    // MARK: - 单个字段

    private var formatText: String {
        let ext = item.url.pathExtension.uppercased()
        switch item.kind {
        case .video: return ext.isEmpty ? "视频" : "视频 · \(ext)"
        case .raw: return ext.isEmpty ? "RAW" : "RAW · \(ext)"
        case .photo: return ext.isEmpty ? "照片" : ext
        }
    }

    private var sizeText: String {
        if let text = details?.fileSizeText, text != "—" { return text }
        return Self.byteText(item.fileSize)
    }

    private var dimensionsText: String? {
        if let text = details?.dimensionsText { return text }
        guard let size = item.pixelSize, size.width > 1, size.height > 1 else { return nil }
        return "\(Int(size.width)) × \(Int(size.height))"
    }

    private var captureDateText: String? {
        guard let date = details?.captureDate ?? item.captureDate else { return nil }
        return Self.dateFormatter.string(from: date)
    }

    private var fileDateText: String? {
        guard let date = details?.fileDate ?? item.fileDate else { return nil }
        return Self.dateFormatter.string(from: date)
    }

    private var audioText: String? {
        guard let channels = details?.audioChannels else { return nil }
        return channels == 1 ? "单声道" : "\(channels) 声道"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static func byteText(_ size: Int64) -> String {
        var value = Double(max(0, size))
        let units = ["B", "KB", "MB", "GB"]
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        guard size > 0 else { return "—" }
        return index == 0
            ? "\(Int(value)) \(units[index])"
            : String(format: "%.1f %@", value, units[index])
    }
}

/// 一行"标签 + 值"，值可以选中复制。
private struct InfoRow: View {
    let label: String
    let value: String
    @Environment(\.viewerTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(DS.Text.secondary)
                .foregroundStyle(theme.faint)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(DS.Text.secondary)
                .foregroundStyle(theme.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
