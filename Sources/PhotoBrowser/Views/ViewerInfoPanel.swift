import SwiftUI
import PhotoBrowserCore

/// 查看器右侧的信息栏：文件 / 相机 / 曝光 / 位置（视频则显示视频属性）。
/// 有字段才显示对应行，缺字段不摆占位。
struct ViewerInfoPanel: View {
    let item: MediaItem
    let details: MediaDetails?
    /// 这张打了几星（0 = 没打）。
    var rating: Int = 0
    /// 点星星改评分。
    var onRate: ((Int) -> Void)? = nil
    /// 同组文件（RAW / 压缩 RAW）。
    var companions: [CompanionIndex.Companion] = []
    /// 「删掉同组的 RAW」。
    var onDeleteCompanions: (() -> Void)? = nil
    /// 这一张是不是「孤儿 RAW」（同组的压缩 RAW 已经不在了）。
    var isOrphanRaw: Bool = false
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

                    // 星星**常驻**：没打星的时候也得能打 ——
                    // 隐藏起来的话，大图里就没法给这张打分，只能回网格。
                    ratingRow

                    if !companions.isEmpty {
                        companionSection
                    }

                    if isOrphanRaw {
                        orphanNotice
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

    /// 打星的标记：详情栏里要一眼看出这张是几星。
    ///
    /// 之前只有网格角标和检视器有，这里（大图右侧的信息栏）没有 ——
    /// 挑片时人在大图里翻，星级信息却要回到网格才看得到。
    private var ratingRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("评分")
                .font(DS.Text.captionEmphasis)
                .foregroundStyle(theme.secondary)
                .textCase(.uppercase)
                .tracking(0.6)
            ratingBadge
        }
    }

    private var ratingBadge: some View {
        HStack(spacing: 6) {
            ForEach(1...5, id: \.self) { index in
                Image(systemName: index <= rating ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(index <= rating ? Color.yellow : theme.faint)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard let onRate else { return }
                        // 再点一次同样的星 = 取消打分（和检视器的行为一致）。
                        onRate(index == rating ? 0 : index)
                    }
            }
            Spacer(minLength: 0)
        }
        .help(rating > 0 ? "已打 \(rating) 星（点星星可改）" : "点星星打分")
    }

    /// 「孤儿 RAW」提示：同组的压缩 RAW 已经不在了。
    ///
    /// 挑片时删了 HIF，RAW 就留下了 —— 这一行告诉用户「它另一半没了」，
    /// 而不是让人以为 App 认不出来。批量清理走菜单「清理孤儿 RAW…」。
    private var orphanNotice: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(DS.Text.caption)
                    .foregroundStyle(.orange)
                Text("孤儿 RAW")
                    .font(DS.Text.captionEmphasis)
                    .foregroundStyle(theme.primary)
            }
            Text("同组的压缩 RAW 已经不在了（多半是挑片时删掉了）。菜单「清理孤儿 RAW…」能一次清掉这一批。")
                .font(DS.Text.caption)
                .foregroundStyle(theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 同组文件：同一张照片的 RAW / 压缩 RAW。
    ///
    /// 挑片时删了 HIF（或删了打星的那张），RAW 就留下了 ——
    /// 这里把另一半摆出来，一键就能一起清掉。
    private var companionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("同组文件")
                .font(DS.Text.captionEmphasis)
                .foregroundStyle(theme.secondary)
                .textCase(.uppercase)
                .tracking(0.6)
            ForEach(companions) { companion in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(companion.item.fileName)
                            .font(DS.Text.secondary)
                            .foregroundStyle(theme.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(companion.relation.label)
                            .font(DS.Text.caption)
                            .foregroundStyle(theme.faint)
                    }
                    // 同伴在**哪个文件夹**里 —— 挑片的人要知道「RAW 那边的文件」具体在哪，
                    // 不然看到一串文件名还是得自己去找。
                    HStack(spacing: 6) {
                        Text(companion.item.url.deletingLastPathComponent().lastPathComponent)
                            .font(DS.Text.caption)
                            .foregroundStyle(theme.faint)
                        Spacer(minLength: 0)
                        Text(MediaFormat.bytes(companion.item.fileSize))
                            .font(DS.Text.caption)
                            .foregroundStyle(theme.faint)
                    }
                }
            }
            if let onDeleteCompanions {
                Button("删掉同组的 \(companions.count) 个文件", action: onDeleteCompanions)
                    .buttonStyle(.link)
                    .font(DS.Text.caption)
                    .padding(.top, 2)
                    .help("移到废纸篓，可以撤销")
            }
        }
    }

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
