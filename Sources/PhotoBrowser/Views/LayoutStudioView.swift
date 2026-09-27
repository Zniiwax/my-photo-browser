import SwiftUI
import AppKit
import PhotoBrowserCore

/// 排版面板：左边是素材（顺序可调），中间是预览，右边是排版与参数。
///
/// 从瀑布流的「已选 N 项」里进来，关掉就回到浏览。
struct LayoutStudioView: View {
    @ObservedObject var state: AppState
    @StateObject private var model: LayoutStudioModel
    @State private var isPickerPresented = false
    @State private var isColorPopoverPresented = false
    @Environment(\.dismiss) private var dismiss

    init(state: AppState, request: LayoutStudioRequest) {
        self.state = state
        _model = StateObject(wrappedValue: LayoutStudioModel(items: request.items, kind: request.kind))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                materialList
                    .frame(width: 240)
                Divider()
                previewPane
                    .frame(maxWidth: .infinity)
                Divider()
                optionsPane
                    .frame(width: 248)
            }
        }
        .frame(minWidth: 1020, minHeight: 640)
        .onAppear { model.render() }
        .onChange(of: model.options) { _, _ in model.scheduleRender() }
        .sheet(isPresented: $isPickerPresented) {
            LayoutMaterialPicker(
                allItems: state.displayItems.filter { $0.kind.isStill },
                alreadyPicked: Set(model.materials.map(\.id)),
                onConfirm: { model.addMaterials($0) })
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.kind.title)
                    .font(.system(size: 15, weight: .semibold))
                Text(model.countSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if model.isRendering {
                ProgressView().controlSize(.small)
            }

            Button("完成") {
                state.closeLayoutStudio()
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(.bar)
    }

    // MARK: - 左：素材

    private var materialList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("素材")
                    .font(.system(size: 11, weight: .semibold))
                Text("\(model.materials.count)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            if let role = model.kind.primaryRoleTitle {
                Text("第 1 张是\(role)，可拖动调整顺序")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            List {
                ForEach(Array(model.materials.enumerated()), id: \.element.id) { position, item in
                    materialRow(position: position, item: item)
                        .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                }
                .onMove { source, destination in
                    model.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            Divider()

            Button {
                isPickerPresented = true
            } label: {
                Label("添加照片", systemImage: "plus")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .help("从当前文件夹再挑几张进来")
        }
        .background(Color.primary.opacity(0.02))
    }

    private func materialRow(position: Int, item: MediaItem) -> some View {
        let isPrimary = position == 0 && model.kind.primaryRoleTitle != nil
        return HStack(spacing: 8) {
            Text("\(position + 1)")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 12, alignment: .trailing)

            StudioThumbnail(url: item.url, maxPixelSize: 128)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(isPrimary ? Color.accentColor : Color.black.opacity(0.08),
                                      lineWidth: isPrimary ? 2 : 0.5))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if isPrimary, let role = model.kind.primaryRoleTitle {
                    Text(role)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            }

            Spacer(minLength: 0)

            VStack(spacing: 0) {
                Button {
                    model.moveUp(position)
                } label: {
                    Image(systemName: "chevron.up").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .disabled(position == 0)

                Button {
                    model.moveDown(position)
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .disabled(position == model.materials.count - 1)
            }
            .foregroundStyle(.secondary)

            Button {
                model.removeMaterial(item.id)
            } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(model.materials.count <= 1)
            .help("从素材里移除")
        }
        .padding(.vertical, 1)
        .help(item.fileName)
    }

    // MARK: - 中：预览

    private var previewPane: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: .windowBackgroundColor).opacity(0.6)

                if let preview = model.preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(20)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                } else if !model.canRender {
                    // 素材不够这个排版：不凑合出图，直接引导补齐。
                    VStack(spacing: 12) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("「\(model.kind.title)」需要至少 \(model.rule.minimum) 张，还差 \(model.shortfall) 张")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button("添加照片") { isPickerPresented = true }
                    }
                } else if model.isPreparing || model.isRendering {
                    ProgressView().controlSize(.small)
                } else {
                    Text(model.status ?? "出不了图")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if model.isPickingColor { pickingLayer }
            }

            if model.outputs.count > 1 {
                Divider()
                outputStrip
            }

            Divider()
            toolbar
        }
    }

    private var outputStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.outputs.indices, id: \.self) { index in
                    Button {
                        model.selectPreview(index)
                    } label: {
                        Image(decorative: model.outputs[index], scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                            .frame(height: 54)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(
                                        index == model.previewIndex ? Color.accentColor : Color.black.opacity(0.1),
                                        lineWidth: index == model.previewIndex ? 2 : 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(height: 74)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if model.kind == .scatterCollage {
                Button {
                    model.shuffle()
                } label: {
                    Label("换一版", systemImage: "dice")
                }
                .help("换一个随机种子，重新摆一次")
            }

            Spacer(minLength: 8)

            if let status = model.status {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !model.lastExportURLs.isEmpty {
                    Button("在访达中显示") { model.revealExport() }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .help("导出位置：\(model.exportDirectory.path)")
                }
            }

            Button {
                model.export()
            } label: {
                Label(
                    model.outputCount > 1 ? "导出 \(model.outputCount) 张" : "导出",
                    systemImage: "square.and.arrow.down")
            }
            .disabled(model.outputs.isEmpty)
            .help("导出到 \(model.exportDirectory.path)")
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(.bar)
    }

    // MARK: - 右：排版与参数

    private var optionsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("排版") {
                    VStack(spacing: 4) {
                        ForEach(LayoutKind.allCases) { kind in
                            layoutRow(kind)
                        }
                    }
                }

                section("画布") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("", selection: Binding(
                            get: { model.options.ratio },
                            set: { model.setRatio($0) })) {
                            ForEach(LayoutOptions.Ratio.allCases) { ratio in
                                Text(ratio.title).tag(ratio)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)

                        HStack(spacing: 8) {
                            Picker("", selection: Binding(
                                get: { model.options.canvasScale },
                                set: { model.setScale($0) })) {
                                ForEach(LayoutOptions.CanvasScale.allCases) { scale in
                                    Text(scale.title).tag(scale)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)

                            Text(model.canvasSizeText ?? "—")
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                }

                section("参数") {
                    kindOptions
                }

                if !model.notes.isEmpty {
                    section("提示") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.orange)
                                        .padding(.top, 2)
                                    Text(note.message)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(Color.primary.opacity(0.02))
    }

    private func layoutRow(_ kind: LayoutKind) -> some View {
        let selected = kind == model.kind
        let enabled = model.canSelect(kind)
        let shortfall = kind.inputRule.shortfall(count: model.materials.count)
        return Button {
            model.select(kind)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    Text(kind.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !enabled {
                    Text("还需 \(shortfall) 张")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.orange)
                        .fixedSize()
                } else if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(kind.requirementText)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    @ViewBuilder
    private var kindOptions: some View {
        if let role = model.colorRoleTitle {
            colorRow(role)
        }
        switch model.kind {
        case .colorBlockSingle:
            slider("色块占比", value: $model.options.split, range: 0.2...0.7, format: percent)
        case .insetPhoto:
            slider("四边留白", value: $model.options.inset, range: 0.02...0.12, format: percent)
        case .scatterCollage:
            slider("底图压暗", value: $model.options.dim, range: 0...0.7, format: percent)
            slider("四周留白", value: $model.options.margin, range: 0.01...0.10, format: percent)
            stepper("小图数量", value: Binding(
                get: { model.options.tiles ?? min(6, max(2, model.materials.count - 1)) },
                set: { model.options.tiles = $0 }), range: 2...6)
        case .threeBand:
            slider("小图条高度", value: $model.options.topRatio, range: 0.10...0.35, format: percent)
            slider("色带高度", value: $model.options.midRatio, range: 0.05...0.30, format: percent)
        case .filmstrip:
            slider("条缝", value: $model.options.seamRatio, range: 0.005...0.06, format: percent)
            stepper("条数", value: $model.options.frames, range: 1...5)
        }
    }

    private func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    // MARK: - 颜色

    private func colorRow(_ role: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(role).font(.system(size: 11))
                Spacer(minLength: 0)
                Button {
                    isColorPopoverPresented = true
                } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill((model.currentColor ?? .black).swiftUIColor)
                            .frame(width: 15, height: 15)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.2)))
                        Text(model.currentColor?.hex ?? "—")
                            .font(.system(size: 10))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(model.colorStateLabel)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("改这一块的颜色")
                .popover(isPresented: $isColorPopoverPresented, arrowEdge: .bottom) {
                    colorPopover
                }
            }
        }
    }

    private var colorPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                model.useAutomaticColor()
                isColorPopoverPresented = false
            } label: {
                pickerRow(
                    icon: "wand.and.stars",
                    title: "自动（从照片取色）",
                    selected: !model.isColorCustomized)
            }
            .buttonStyle(.plain)

            Button {
                model.beginPickingColor()
                isColorPopoverPresented = false
            } label: {
                pickerRow(
                    icon: "eyedropper",
                    title: "从照片上取色…",
                    selected: model.options.sampleRegion != nil)
            }
            .buttonStyle(.plain)

            Divider()

            Text("同族色")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Array((model.autoColor?.familyVariants ?? []).enumerated()), id: \.offset) { _, color in
                    let isCurrent = model.options.fixedColor == color
                    Button {
                        model.setFixedColor(color)
                        isColorPopoverPresented = false
                    } label: {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(color.swiftUIColor)
                            .frame(width: 26, height: 26)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(
                                        isCurrent ? Color.accentColor : Color.primary.opacity(0.15),
                                        lineWidth: isCurrent ? 2 : 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(color.hex)
                }
            }

            Divider()

            ColorPicker(
                "自定义…",
                selection: Binding(
                    get: { (model.options.fixedColor ?? model.currentColor ?? .black).swiftUIColor },
                    set: { model.setFixedColor(LayoutColor($0)) }),
                supportsOpacity: false)
                .font(.system(size: 11))
        }
        .padding(12)
        .frame(width: 236)
    }

    private func pickerRow(icon: String, title: String, selected: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .frame(width: 14)
            Text(title).font(.system(size: 11))
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - 在预览上取色

    private var pickingLayer: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        guard let canvas = model.currentPlan?.canvasSize,
                              let point = canvasPoint(
                                from: value.location,
                                canvas: canvas,
                                viewport: proxy.size) else {
                            model.notePickMissed()
                            return
                        }
                        model.pickColor(atCanvasPoint: point)
                    })

                VStack(spacing: 8) {
                    Text("在照片上点一下取色")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 8)

                    Button("取消") { model.cancelPickingColor() }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
            }
        }
    }

    /// 预览上的点 → 画布像素坐标。
    /// 预览是按 fit 缩放显示的，还要扣掉显示图片时留的 20pt 内边距。
    private func canvasPoint(from location: CGPoint, canvas: CGSize, viewport: CGSize) -> CGPoint? {
        let padding: CGFloat = 20
        guard canvas.width > 1, canvas.height > 1 else { return nil }
        let available = CGSize(
            width: max(1, viewport.width - padding * 2),
            height: max(1, viewport.height - padding * 2))
        let scale = min(available.width / canvas.width, available.height / canvas.height)
        guard scale > 0 else { return nil }

        let displayed = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        let origin = CGPoint(
            x: (viewport.width - displayed.width) / 2,
            y: (viewport.height - displayed.height) / 2)
        let point = CGPoint(
            x: (location.x - origin.x) / scale,
            y: (location.y - origin.y) / scale)
        guard point.x >= 0, point.y >= 0,
              point.x <= canvas.width, point.y <= canvas.height else { return nil }
        return point
    }

    // MARK: - 通用控件

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func slider(
        _ title: String,
        value: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 11))
                Spacer()
                Text(format(Double(value.wrappedValue)))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func stepper(
        _ title: String,
        value: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        HStack {
            Text(title).font(.system(size: 11))
            Spacer()
            Stepper("", value: value, in: range)
                .labelsHidden()
            Text("\(value.wrappedValue)")
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
        }
    }
}
