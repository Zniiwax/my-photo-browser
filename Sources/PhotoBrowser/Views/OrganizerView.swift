import SwiftUI
import AppKit
import PhotoBrowserCore

/// 「整理文件夹」面板。
///
/// 把一堆刚导出的文件（RAW / HIF / iPhone 照片 / 视频混在一起）按
/// **照片·视频 → 日期 →（照片类型）** 的结构分类好。
///
/// 界面上分三块：左边是「从哪来、到哪去、怎么分」，右边是预览与结果。
/// 执行之前一定要先看过预览 —— 预览里的目标路径就是文件最终会去的地方。
struct OrganizerView: View {
    @StateObject private var model: OrganizerModel
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    /// 执行前的二次确认。
    @State private var isConfirmingExecute = false

    init(state: AppState, request: OrganizerRequest) {
        self.state = state
        _model = StateObject(wrappedValue: OrganizerModel(request: request))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                settings
                    .frame(width: 320)
                Divider()
                preview
            }
            Divider()
            footer
        }
        .frame(width: 900, height: 620)
        .confirmationDialog(
            "开始整理 \(model.plan?.entries.count ?? 0) 个文件？",
            isPresented: Binding(
                get: { isConfirmingExecute },
                set: { if !$0 { isConfirmingExecute = false } }),
            titleVisibility: .visible
        ) {
            Button(model.moveMode == .move ? "移动文件" : "复制文件") {
                isConfirmingExecute = false
                model.execute()
            }
            Button("取消", role: .cancel) { isConfirmingExecute = false }
        } message: {
            Text(executeMessage)
        }
        .onReceive(model.$runResult) { result in
            guard let result, !result.dryRun else { return }
            // 整理完把工作区对上磁盘：源目录少了文件、分类目录多了文件。
            var paths: Set<String> = []
            if let source = model.source { paths.insert(source.path) }
            for entry in model.plan?.entries ?? [] {
                if let target = entry.target {
                    paths.insert(target.deletingLastPathComponent().path)
                }
            }
            state.refreshAfterOrganizing(directories: paths.map { URL(fileURLWithPath: $0) })
        }
    }

    // MARK: - 头

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.badge.gearshape")
                .font(DS.Text.iconLarge)
                .foregroundStyle(.secondary)
            Text("整理文件夹")
                .font(DS.Text.title)
            Spacer()
            if let progress = model.progress {
                Text("\(progress.done) / \(progress.total)")
                    .font(DS.Text.captionNumber)
                    .foregroundStyle(.secondary)
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 110)
            }
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
    }

    // MARK: - 左边：设置

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                folderRow(
                    title: "源文件夹",
                    value: model.source?.path,
                    placeholder: "选一个装着待整理文件的文件夹",
                    action: chooseSource)

                folderRow(
                    title: "整理到",
                    value: model.destination?.path,
                    placeholder: "分类后的文件放哪",
                    action: chooseDestination)

                Divider()

                sectionTitle("怎么分")

                Picker("日期", selection: $model.layout) {
                    ForEach(OrganizerLayout.allCases, id: \.self) { layout in
                        Text(layout.label).tag(layout)
                    }
                }
                .pickerStyle(.menu)

                Toggle("照片和视频分开", isOn: $model.splitMedia)
                Toggle("照片再分 HIF / RAW / iPhone", isOn: $model.splitPhotos)
                    .disabled(!model.splitMedia)
                    .help("同一天只有一种类型时不会多套一层目录")
                Toggle("其它文件也一并归档", isOn: $model.includeOthers)

                Divider()

                sectionTitle("同名文件冲突时")

                Picker("处理方式", selection: $model.conflictPolicy) {
                    ForEach(OrganizerConflictPolicy.allCases, id: \.self) { policy in
                        Text(policy.label).tag(policy)
                    }
                }
                .pickerStyle(.menu)

                Picker("搬文件", selection: $model.moveMode) {
                    ForEach(OrganizerMoveMode.allCases, id: \.self) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .help("移动后原位置就没有了；复制会保留原件")
            }
            .padding(DS.Space.l)
        }
        .background(DS.Surface.panel)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(DS.Text.captionEmphasis)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.6)
    }

    private func folderRow(
        title: String,
        value: String?,
        placeholder: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack {
                sectionTitle(title)
                Spacer()
                Button("选择…", action: action)
                    .buttonStyle(.link)
                    .font(DS.Text.caption)
            }
            Text(value ?? placeholder)
                .font(DS.Text.caption)
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
                .lineLimit(2)
                .truncationMode(.head)
                .textSelection(.enabled)
        }
    }

    // MARK: - 右边：预览

    @ViewBuilder
    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let plan = model.plan {
                summary(plan)
                Divider()
                entriesList(plan)
            } else if model.isPlanning {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在读取拍摄日期…")
                        .font(DS.Text.secondary)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(DS.Text.illustration)
                        .foregroundStyle(.tertiary)
                    Text("选好源文件夹后点「预览」")
                        .font(DS.Text.primary)
                        .foregroundStyle(.secondary)
                    Text("预览只读磁盘，不会动任何文件。")
                        .font(DS.Text.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func summary(_ plan: OrganizerPlan) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.l) {
                stat("待整理", "\(plan.entries.count)", DS.Text.primaryNumber)
                stat("照片", "\(plan.countsByKind[.photo] ?? 0)", DS.Text.primaryNumber)
                stat("视频", "\(plan.countsByKind[.video] ?? 0)", DS.Text.primaryNumber)
                stat("跳过", "\(plan.skipped.count)", DS.Text.secondaryNumber)
                stat("体积", MediaFormat.bytes(plan.totalSize), DS.Text.secondaryNumber)
                Spacer()
            }
            if !plan.countsByVariant.isEmpty {
                HStack(spacing: DS.Space.s) {
                    ForEach(OrganizerPhotoVariant.allCases, id: \.self) { variant in
                        if let count = plan.countsByVariant[variant], count > 0 {
                            Text("\(variant.label) \(count)")
                                .font(DS.Text.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            if let span = plan.dateSpan {
                Text("日期范围：\(dateText(span.lowerBound)) — \(dateText(span.upperBound))")
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
            }
            if !plan.errors.isEmpty {
                Text(plan.errors.prefix(3).joined(separator: "\n"))
                    .font(DS.Text.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
        .padding(DS.Space.m)
    }

    private func stat(_ label: String, _ value: String, _ font: Font) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(font)
            Text(label)
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func entriesList(_ plan: OrganizerPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(plan.entries.prefix(400)) { entry in
                    entryRow(entry)
                }
                if plan.entries.count > 400 {
                    Text("还有 \(plan.entries.count - 400) 个没列出来。")
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, DS.Space.xs)
                }
                if !plan.skipped.isEmpty {
                    Divider().padding(.vertical, DS.Space.xs)
                    Text("跳过的（\(plan.skipped.count)）")
                        .font(DS.Text.captionEmphasis)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, DS.Space.m)
                        .padding(.bottom, DS.Space.xs)
                    ForEach(plan.skipped.prefix(60)) { entry in
                        HStack(spacing: 6) {
                            Image(systemName: "minus.circle")
                                .font(DS.Text.caption)
                                .foregroundStyle(.tertiary)
                            Text(entry.source.lastPathComponent)
                                .font(DS.Text.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(entry.skipReason ?? "")
                                .font(DS.Text.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, 1)
                    }
                }
            }
            .padding(.vertical, DS.Space.xs)
        }
    }

    private func entryRow(_ entry: OrganizerPlanEntry) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: icon(for: entry))
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.source.lastPathComponent)
                    .font(DS.Text.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(relativePath(entry.target))
                    .font(DS.Text.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Text(MediaFormat.bytes(entry.size))
                .font(DS.Text.captionNumber)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, 3)
    }

    private func icon(for entry: OrganizerPlanEntry) -> String {
        switch entry.kind {
        case .photo:
            switch entry.variant {
            case .hif: return "hif"
            case .raw: return "camera.aperture"
            case .iphone: return "iphone"
            case .other: return "photo"
            case nil: return "photo"
            }
        case .video: return "film"
        case .sidecar: return "doc.text"
        case .other: return "doc"
        }
    }

    /// 目标路径相对目标根的样子（省得每行都写一长串前缀）。
    private func relativePath(_ target: URL?) -> String {
        guard let target, let destination = model.destination else { return "" }
        let base = destination.standardizedFileURL.path
        let full = target.standardizedFileURL.path
        guard full.hasPrefix(base) else { return full }
        return String(full.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: DS.Space.s) {
            if let status = model.statusText {
                Text(status)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()

            Button("撤销上次整理") { model.undoLastRun() }
                .disabled(model.isRunning || model.destination == nil)
                .help("读整理目录里的日志，把搬走的文件搬回来")

            Button("预览") { model.buildPlan() }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canPlan)

            Button("开始整理…") { isConfirmingExecute = true }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canExecute)

            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.m)
    }

    private var executeMessage: String {
        guard let plan = model.plan else { return "" }
        let count = plan.entries.count
        let bytes = MediaFormat.bytes(plan.totalSize)
        if model.moveMode == .move {
            return "会把 \(count) 个文件（\(bytes)）从源文件夹移到目标文件夹。整理完可以撤销。"
        }
        return "会复制 \(count) 个文件（\(bytes)）到目标文件夹，原件保留。"
    }

    // MARK: - 选文件夹

    private func chooseSource() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选择"
        panel.message = "选择装着待整理文件的文件夹"
        if let source = model.source { panel.directoryURL = source }
        if panel.runModal() == .OK, let url = panel.url {
            model.setSource(url)
        }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择分类后的文件放哪（可以新建文件夹）"
        if let destination = model.destination { panel.directoryURL = destination }
        if panel.runModal() == .OK, let url = panel.url {
            model.destination = url
        }
    }
}
