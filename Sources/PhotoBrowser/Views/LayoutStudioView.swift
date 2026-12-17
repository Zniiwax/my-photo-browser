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
    /// 正在拖的那张照片（起点几何），nil = 这一下不是拖动照片。
    @State private var photoDrag: LayoutStudioModel.PhotoDrag?
    /// 正在拖的那张小图（散落拼贴的自由摆位）。
    @State private var tileDrag: LayoutStudioModel.TileDrag?
    /// 正在捏合的那张小图（散落拼贴的缩放）。
    @State private var tileScale: LayoutStudioModel.TileScale?
    /// 这一段拖动已经开始 —— 命中与否都记，免得每帧都重新命中一次。
    @State private var isDraggingPhoto = false
    @Environment(\.dismiss) private var dismiss
    /// sheet 的尺寸，只在第一次构建时算一次。
    private let sheetSize = LayoutStudioView.preferredSheetSize()

    init(state: AppState, request: LayoutStudioRequest) {
        self.state = state
        // 导出跟着主界面选中的文件夹走；面板打开期间这个目录固定，不会中途跳到别的目录去。
        _model = StateObject(wrappedValue: LayoutStudioModel(
            items: request.items, kind: request.kind, exportDirectory: state.folderURL))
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
        .frame(width: sheetSize.width, height: sheetSize.height)
        .onAppear { model.render() }
        .onChange(of: model.options) { _, _ in model.scheduleRender() }
        .sheet(isPresented: $isPickerPresented) {
            LayoutMaterialPicker(
                allItems: state.displayItems.filter { $0.kind.isStill },
                alreadyPicked: Set(model.materials.map(\.id)),
                onConfirm: { model.addMaterials($0) })
        }
    }

    /// sheet 的尺寸必须给定，不能让它跟着内容长。
    ///
    /// sheet 不给尺寸时，SwiftUI 拿内容的**理想高度**当 sheet 高度；而 `ScrollView` 的理想高度
    /// 恰恰是它内容的完整高度。右边那列于是变成「比窗口还高的 sheet，下半截被窗口裁掉」——
    /// ScrollView 以为自己有整块视口（实际只露出一半），滚轮滚它纹丝不动。
    /// 左栏是 List，有自己的滚动实现，所以只有右边看起来是坏的。
    static func preferredSheetSize() -> CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        // sheet 挂在主窗口上，比窗口大就会盖住整个窗口、甚至顶出屏幕 —— 所以跟窗口取小。
        let window = MainWindowSize.current
        let available = window ?? screen
        let width = min(max(1020, available.width - 80), 1400)
        let height = min(max(560, available.height - 90), 1000)
        DebugLog.log("studio sheet 尺寸 \(width)×\(height)（主窗口 \(window?.width ?? -1)×\(window?.height ?? -1)，屏幕 \(screen.width)×\(screen.height)）")
        return CGSize(width: width, height: height)
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.kind.title)
                    .font(DS.Text.title)
                Text(model.countSummary)
                    .font(DS.Text.primary)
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
                    .font(DS.Text.secondaryEmphasis)
                Text("\(model.materials.count)")
                    .font(DS.Text.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            if let role = model.kind.primaryRoleTitle {
                Text("第 1 张是\(role)，可拖动调整顺序")
                    .font(DS.Text.caption)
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
                    .font(DS.Text.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .help("从当前文件夹再挑几张进来")
        }
        .background(DS.Surface.panel)
    }

    private func materialRow(position: Int, item: MediaItem) -> some View {
        let isPrimary = position == 0 && model.kind.primaryRoleTitle != nil
        // 1:1 排版（色块 + 单图 / 内缩单图 / 相机相框）「每张各出一张」，
        // 顺序和主次都没有意义 —— 序号和上下箭头只会占掉本就不够的宽度。
        let showsOrder = !model.kind.inputRule.perInput
        return HStack(spacing: 8) {
            if showsOrder {
                Text("\(position + 1)")
                    .font(DS.Text.captionEmphasis)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 12, alignment: .trailing)
            }

            StudioThumbnail(url: item.url, maxPixelSize: 128)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                        .strokeBorder(isPrimary ? Color.accentColor : DS.Surface.hairline,
                                      lineWidth: isPrimary ? 2 : 0.5))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(DS.Text.secondary)
                    .lineLimit(1)
                    // 从尾巴截：`IMG_2001_exif.jpg` 和 `IMG_1021.jpg` 的区别在开头和中间，
                    // 中间截断会把两串都变成 `IMG_...jpg`，等于没有文件名。
                    .truncationMode(.tail)
                if isPrimary, let role = model.kind.primaryRoleTitle {
                    Text(role)
                        .font(DS.Text.glyph)
                        .foregroundStyle(Color.accentColor)
                }
            }

            Spacer(minLength: 0)

            if showsOrder {
                VStack(spacing: 0) {
                    Button {
                        model.moveUp(position)
                    } label: {
                        Image(systemName: "chevron.up").font(DS.Text.glyph)
                    }
                    .buttonStyle(.plain)
                    .disabled(position == 0)

                    Button {
                        model.moveDown(position)
                    } label: {
                        Image(systemName: "chevron.down").font(DS.Text.glyph)
                    }
                    .buttonStyle(.plain)
                    .disabled(position == model.materials.count - 1)
                }
                .foregroundStyle(.secondary)
            }

            Button {
                model.removeMaterial(item.id)
            } label: {
                Image(systemName: "xmark").font(DS.Text.glyph)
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
                DS.Surface.canvas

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
                            .font(DS.Text.illustration)
                            .foregroundStyle(.secondary)
                        Text("「\(model.kind.title)」需要至少 \(model.rule.minimum) 张，还差 \(model.shortfall) 张")
                            .font(DS.Text.primary)
                            .foregroundStyle(.secondary)
                        Button("添加照片") { isPickerPresented = true }
                    }
                } else if model.isPreparing || model.isRendering {
                    ProgressView().controlSize(.small)
                } else {
                    Text(model.status ?? "出不了图")
                        .font(DS.Text.primary)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if model.isPickingColor {
                    pickingLayer
                } else if model.preview != nil {
                    photoDragLayer
                }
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
                                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                    .strokeBorder(
                                        index == model.previewIndex ? Color.accentColor : DS.Surface.hairline,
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
                    .font(DS.Text.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !model.lastExportURLs.isEmpty {
                    Button("在访达中显示") { model.revealExport() }
                        .buttonStyle(.link)
                        .font(DS.Text.secondary)
                        .help("导出位置（主界面选中的文件夹）：\(model.exportDirectory.path)")
                }
            }

            Button {
                model.export()
            } label: {
                Label(
                    exportButtonTitle,
                    systemImage: "square.and.arrow.down")
            }
            .disabled(model.outputs.isEmpty && !model.shouldStreamExport)
            .help(model.shouldStreamExport
                  ? "这批有 \(model.materials.count) 张，超过一次留在内存里的上限 —— 会改成「出一张写一张」，不逐张预览"
                  : "导出到主界面选中的文件夹：\(model.exportDirectory.path)")

            if let progress = model.streamingExportProgress {
                Text("已写 \(progress.done)/\(progress.total)")
                    .font(DS.Text.captionNumber)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(.bar)
    }

    // MARK: - 右：排版与参数

    /// 导出按钮上的字。超过内存上限的那一批会改成流式，按钮上直接写出来。
    private var exportButtonTitle: String {
        if model.shouldStreamExport {
            return "流式导出 \(model.materials.count) 张"
        }
        return model.outputCount > 1 ? "导出 \(model.outputCount) 张" : "导出"
    }

    private var optionsPane: some View {
        VStack(spacing: 0) {
            scrollableOptions
            Divider()
            // 相框模板等选项很长；格式始终留在导出按钮旁，不跟着选项滚走。
            exportOptions
                .padding(DS.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
        .background(DS.Surface.panel)
    }

    private var scrollableOptions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                section("排版") {
                    VStack(spacing: 4) {
                        ForEach(LayoutKind.allCases) { kind in
                            layoutRow(kind)
                        }
                    }
                }

                Divider()
                section("画布") {
                    VStack(alignment: .leading, spacing: 8) {
                        if model.kind == .frame {
                            // 相框的画布是「照片 + 留白」，成品是全分辨率的，
                            // 所以比例和尺寸档对它没有意义。
                            Text("跟照片同尺寸 + 留白 · \(model.canvasSizeText ?? "—")")
                                .font(DS.Text.caption)
                                .foregroundStyle(.secondary)
                        } else if model.kind == .mixedPack && model.options.packNativeSize {
                            // 原图尺寸模式下画布由排布结果决定，比例和尺寸档都不生效。
                            Text("原图尺寸 · 画布按拼图总尺寸 · \(model.canvasSizeText ?? "—")")
                                .font(DS.Text.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: DS.Space.s) {
                                Picker("画布比例", selection: Binding(
                                    get: { model.options.ratio },
                                    set: { model.setRatio($0) })) {
                                    ForEach(LayoutOptions.Ratio.allCases) { ratio in
                                        Text(ratio.title).tag(ratio)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)

                                Text(model.canvasSizeText ?? "—")
                                    .font(DS.Text.captionNumber)
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }

                            Picker("画布倍率", selection: Binding(
                                get: { model.options.canvasScale },
                                set: { model.setScale($0) })) {
                                ForEach(LayoutOptions.CanvasScale.allCases) { scale in
                                    Text(scale.title).tag(scale)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                        }

                        if model.canMovePhotos || model.canMoveTiles {
                            HStack(alignment: .top, spacing: 8) {
                                Text(model.kind == .mixedPack
                                     ? "拖动照片挪位置（只挪动，不缩放，保持原图清晰）"
                                     : model.canMoveTiles
                                         ? "拖动小图挪位置 · 触控板捏合缩放小图 · 按住 ⌥ 拖动换照片的裁切"
                                         : "在预览上拖动照片，换它露出来的那一块")
                                    .font(DS.Text.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if model.hasManualFocus {
                                    Button("重置位置") { model.resetPhotoFocus() }
                                        .buttonStyle(.link)
                                        .font(DS.Text.caption)
                                        .fixedSize()
                                }
                                if model.hasScaledTiles {
                                    Button("还原小图") { model.resetTileScales() }
                                        .buttonStyle(.link)
                                        .font(DS.Text.caption)
                                        .fixedSize()
                                }
                            }
                        }
                    }
                }

                Divider()
                section("样式") {
                    kindOptions
                }

                if !model.notes.isEmpty {
                    section("提示") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(DS.Text.glyph)
                                        .foregroundStyle(.orange)
                                        .padding(.top, 2)
                                    Text(note.message)
                                        .font(DS.Text.secondary)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(DS.Space.l)
        }
    }

    private var exportOptions: some View {
        section("导出格式") {
            Picker("导出格式", selection: $model.exportFormat) {
                ForEach(ExportFormat.allCases) { format in
                    Text(format == .png ? "PNG · 无损" : "JPG · 更小").tag(format)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            Text(model.exportFormat == .png
                 ? "保留全部细节，文件较大；平台转发时仍可能被重新压缩。"
                 : "高质量 JPEG（94%），文件小得多；每次保存都会再损失一点细节。")
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
                        .font(selected ? DS.Text.primaryEmphasis : DS.Text.primary)
                    Text(kind.subtitle)
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !enabled {
                    Text("还需 \(shortfall) 张")
                        .font(DS.Text.glyph)
                        .foregroundStyle(.orange)
                        .fixedSize()
                } else if selected {
                    Image(systemName: "checkmark")
                        .font(DS.Text.captionEmphasis)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(kind.requirementText)
                        .font(DS.Text.glyph)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                    .fill(selected ? DS.Surface.selected : DS.Surface.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    @ViewBuilder
    private var kindOptions: some View {
        if let role = model.colorRoleTitle {
            // 色带拉到 0 就看不见那条带子了，颜色自然也改不出效果 —— 置灰说清楚，
            // 免得当成「选了色没反应」。
            let bandHidden = model.kind == .threeBand && model.options.midRatio <= 0.0001
            colorRow(role)
                .disabled(bandHidden)
                .opacity(bandHidden ? 0.45 : 1)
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
                get: { min(model.options.tiles ?? model.maxTileCount, model.maxTileCount) },
                set: { model.setTileCount($0) }), range: 1...model.maxTileCount)
        case .threeBand:
            slider("小图条高度", value: $model.options.topRatio, range: 0.10...0.35, format: percent)
            // 0 是合法值：就是不要这条色带，小图条和大图直接相接。
            slider("色带高度", value: $model.options.midRatio, range: 0...0.30, format: percent)
        case .filmstrip:
            slider("条缝", value: $model.options.seamRatio, range: 0...0.06, format: percent)
            stepper("条数", value: $model.options.frames, range: 1...5)
        case .stitch:
            slider("拼接间距", value: $model.options.stitchGap, range: 0...40, format: pixels)
        case .frame:
            frameOptions
        case .mixedPack:
            HStack(spacing: DS.Space.s) {
                Circle()
                    .fill(model.options.packBackground == .black ? Color.black : Color.white)
                    .overlay(Circle().strokeBorder(Color.secondary.opacity(0.6)))
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                Text("底色")
                    .font(DS.Text.secondary)
                Picker("底色", selection: $model.options.packBackground) {
                    Text("黑色").tag(LayoutOptions.PackBackground.black)
                    Text("白色").tag(LayoutOptions.PackBackground.white)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            slider("图间距", value: $model.options.packGap, range: 0...0.05, format: percent)
            slider("四周留白", value: $model.options.packPadding, range: 0...0.06, format: percent)
            Toggle("原图尺寸拼接（更清晰，成品更大）", isOn: $model.options.packNativeSize)
                .font(DS.Text.secondary)
        }
    }

    /// 相框的专属参数：选模板 + 调留白。
    @ViewBuilder
    private var frameOptions: some View {
        // 模板有 22 个，光看名字选不出来 —— 每个都带一张用当前照片出的实拍小样。
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(FrameTemplate.grouped(), id: \.family) { group in
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Text(group.family.title)
                        .font(DS.Text.captionEmphasis)
                        .foregroundStyle(.secondary)

                    templateGrid(group.templates)
                }
            }
        }

        slider("留白", value: $model.options.frameMarginScale, range: 0.5...1.8, format: percent)

        stickerOptions
    }

    // MARK: - 手写贴纸

    /// 贴纸位置：九宫格。上/下两排落在留白里，中间那排压在照片上。
    private static let stickerSlots: [FrameAnchor] = [
        FrameAnchor(region: .top, align: .start, position: .center, inset: 0.05),
        FrameAnchor(region: .top, align: .center, position: .center, inset: 0.05),
        FrameAnchor(region: .top, align: .end, position: .center, inset: 0.05),
        FrameAnchor(region: .full, align: .start, position: .at(0.5), inset: 0.05),
        FrameAnchor(region: .full, align: .center, position: .at(0.5), inset: 0.05),
        FrameAnchor(region: .full, align: .end, position: .at(0.5), inset: 0.05),
        FrameAnchor(region: .bottom, align: .start, position: .center, inset: 0.055),
        FrameAnchor(region: .bottom, align: .center, position: .center, inset: 0.055),
        FrameAnchor(region: .bottom, align: .end, position: .center, inset: 0.055)
    ]

    /// 贴纸可选的颜色。手写贴纸基本就是墨、白、金这三种。
    ///
    /// 金色用经典金属金 #D4AF37（饱和度 74%）。原来那个 #C8A96A 饱和度只有 47%，
    /// 落在照片上其实是米卡其色，不是金 —— 金标模板那个 #B08D4C 是给白底字标用的老金，
    /// 更暗，压在照片上也不合适。
    private static let stickerTints: [LayoutColor] = [
        .frameInk,
        .white,
        LayoutColor(red: 0xD4, green: 0xAF, blue: 0x37)
    ]

    @ViewBuilder
    private var stickerOptions: some View {
        section("手写贴纸") {
            VStack(alignment: .leading, spacing: DS.Space.s) {
                if model.stickerImage == nil {
                    Button {
                        model.chooseStickerFile()
                    } label: {
                        Label("选择手写图…", systemImage: "signature")
                            .font(DS.Text.secondary)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)

                    Text("白底黑字的手写图（照片 / 扫描 / 截图都行），本地抠成透明再贴上去。不联网。")
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    stickerThumbnailRow
                    stickerPositionGrid
                    slider("大小", value: Binding(
                        get: { model.options.sticker?.size ?? 0.055 },
                        set: { model.setStickerSize($0) }),
                        range: 0.02...0.16) { String(format: "%.1f%%", $0 * 100) }
                    slider("不透明度", value: Binding(
                        get: { model.options.sticker?.opacity ?? 1 },
                        set: { model.setStickerOpacity($0) }),
                        range: 0.2...1, format: percent)
                    stickerTintRow

                    if let warning = model.stickerWarning {
                        Text(warning)
                            .font(DS.Text.caption)
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let status = model.stickerStatus {
                    Text(status)
                        .font(DS.Text.caption)
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// 素材缩略图 + 换 / 移除。
    private var stickerThumbnailRow: some View {
        HStack(spacing: DS.Space.s) {
            if let image = model.stickerImage {
                // 抠图结果是黑字透明，垫一层浅色才看得见。
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 60, height: 34)
                    .overlay {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(2)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
            }
            Text(model.stickerName ?? "手写贴纸")
                .font(DS.Text.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button {
                model.chooseStickerFile()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(DS.Text.glyph)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("换一张")

            Button {
                model.removeSticker()
            } label: {
                Image(systemName: "xmark").font(DS.Text.glyph)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("去掉贴纸")
        }
    }

    /// 九宫格选位置。
    private var stickerPositionGrid: some View {
        let current = model.options.sticker?.anchor
        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text("位置").font(DS.Text.secondary)
            VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { column in
                            let anchor = Self.stickerSlots[row * 3 + column]
                            let selected = current.map {
                                $0.region == anchor.region && $0.align == anchor.align
                                    && $0.position == anchor.position
                            } ?? false
                            Button {
                                model.setStickerAnchor(anchor)
                            } label: {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(selected ? Color.accentColor : DS.Surface.card)
                                    .frame(width: 26, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help(Self.stickerSlotTitle(row: row, column: column))
                        }
                    }
                }
            }
        }
    }

    private static func stickerSlotTitle(row: Int, column: Int) -> String {
        let vertical = ["上留白", "压在照片上", "下留白"][row]
        let horizontal = ["靠左", "居中", "靠右"][column]
        return "\(vertical) · \(horizontal)"
    }

    /// 贴纸颜色：墨 / 白 / 金 + 自定义。
    private var stickerTintRow: some View {
        let current = model.options.sticker?.tint
        return HStack(spacing: DS.Space.s) {
            Text("颜色").font(DS.Text.secondary)
            Spacer(minLength: 0)
            ForEach(Array(Self.stickerTints.enumerated()), id: \.offset) { _, color in
                Button {
                    model.setStickerTint(color)
                } label: {
                    RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                        .fill(color.swiftUIColor)
                        .frame(width: 20, height: 20)
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                .strokeBorder(
                                    current == color ? Color.accentColor : DS.Surface.border,
                                    lineWidth: current == color ? 2 : 0.5))
                }
                .buttonStyle(.plain)
                .help(color.hex)
            }
            ColorPicker(
                "",
                selection: Binding(
                    get: { (current ?? .frameInk).swiftUIColor },
                    set: { model.setStickerTint(LayoutColor($0)) }),
                supportsOpacity: false)
                .labelsHidden()
                .frame(width: 34)
                .help("自定义颜色")
        }
    }

    /// 两列的模板格。
    ///
    /// 这里**刻意不用 LazyVGrid**：它把自己暴露成一个独立的可滚动容器（AX 里就是一个「集合」，
    /// 还带 ScrollToTop / ScrollToBottom），滚轮在这种格子上会被它吃掉，外面那列参数就滚不动了。
    /// 一共 22 个格子，本来也不需要懒加载。
    @ViewBuilder
    private func templateGrid(_ templates: [FrameTemplate]) -> some View {
        let columns = 2
        let rows: [[FrameTemplate]] = stride(from: 0, to: templates.count, by: columns).map {
            Array(templates[$0..<min($0 + columns, templates.count)])
        }
        VStack(spacing: DS.Space.s) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: DS.Space.s) {
                    ForEach(rows[index]) { template in
                        templateCard(template)
                    }
                    // 补齐空位，落单的那个格子不会被拉满整行。
                    ForEach(0..<(columns - rows[index].count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
        }
    }

    /// 一个模板：小样 + 名字，选中的加一圈强调色。
    private func templateCard(_ template: FrameTemplate) -> some View {
        let selected = model.options.frameTemplateID == template.id
        return Button {
            model.setFrameTemplate(template.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Rectangle()
                    .fill(DS.Surface.card)
                    .frame(height: 62)
                    .overlay {
                        if let image = model.templateThumbnails[template.id] {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            .strokeBorder(
                                selected ? Color.accentColor : DS.Surface.hairline,
                                lineWidth: selected ? 2 : 0.5))

                Text(template.name)
                    .font(DS.Text.caption)
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .help(template.name)
    }

    private func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    /// 像素值（长图拼接的段间距用）。
    private func pixels(_ value: Double) -> String {
        String(format: "%.0f px", value)
    }

    // MARK: - 颜色

    private func colorRow(_ role: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(role).font(DS.Text.secondary)
                Spacer(minLength: 0)
                Button {
                    isColorPopoverPresented = true
                } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            .fill((model.currentColor ?? .black).swiftUIColor)
                            .frame(width: 15, height: 15)
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                    .strokeBorder(DS.Surface.border))
                        Text(model.currentColor?.hex ?? "—")
                            .font(DS.Text.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(model.colorStateLabel)
                            .font(DS.Text.glyph)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(DS.Text.glyph)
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
                .font(DS.Text.captionEmphasis)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Array((model.autoColor?.familyVariants ?? []).enumerated()), id: \.offset) { _, color in
                    let isCurrent = model.options.fixedColor == color
                    Button {
                        model.setFixedColor(color)
                        isColorPopoverPresented = false
                    } label: {
                        RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                            .fill(color.swiftUIColor)
                            .frame(width: 26, height: 26)
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                                    .strokeBorder(
                                        isCurrent ? Color.accentColor : DS.Surface.border,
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
                .font(DS.Text.secondary)
        }
        .padding(12)
        .frame(width: 236)
    }

    private func pickerRow(icon: String, title: String, selected: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(DS.Text.secondary)
                .frame(width: 14)
            Text(title).font(DS.Text.secondary)
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(DS.Text.captionEmphasis)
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
                        .font(DS.Text.secondaryEmphasis)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 8)

                    Button("取消") { model.cancelPickingColor() }
                        .buttonStyle(.link)
                        .font(DS.Text.secondary)
                }
            }
        }
    }

    /// 预览上的点 → 画布像素坐标。
    private func canvasPoint(from location: CGPoint, canvas: CGSize, viewport: CGSize) -> CGPoint? {
        guard let mapping = canvasMapping(canvas: canvas, viewport: viewport) else { return nil }
        let point = CGPoint(
            x: (location.x - mapping.origin.x) / mapping.scale,
            y: (location.y - mapping.origin.y) / mapping.scale)
        guard point.x >= 0, point.y >= 0,
              point.x <= canvas.width, point.y <= canvas.height else { return nil }
        return point
    }

    /// 预览的显示几何：画布左上角在视图里的位置 + 缩放比。
    ///
    /// 预览是按 fit 缩放显示的，还要扣掉显示图片时留的 20pt 内边距。
    /// 拖动要知道那个缩放比，才能把「拖了多少点」换算成画布像素。
    private struct CanvasMapping {
        let origin: CGPoint
        let scale: CGFloat
    }

    private func canvasMapping(canvas: CGSize, viewport: CGSize) -> CanvasMapping? {
        let padding: CGFloat = 20
        guard canvas.width > 1, canvas.height > 1 else { return nil }
        let available = CGSize(
            width: max(1, viewport.width - padding * 2),
            height: max(1, viewport.height - padding * 2))
        let scale = min(available.width / canvas.width, available.height / canvas.height)
        guard scale > 0 else { return nil }
        let displayed = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        return CanvasMapping(
            origin: CGPoint(
                x: (viewport.width - displayed.width) / 2,
                y: (viewport.height - displayed.height) / 2),
            scale: scale)
    }

    // MARK: - 拖动照片，调裁切位置

    /// 在预览上按住照片拖：换它在格子里露出来的那块。
    ///
    /// 散落拼贴里这个手势归「挪小图」（那里的格子是自由摆的，挪位置才是用户想干的事），
    /// 想调裁切就按住 ⌥ —— 别的排版格子是定死的，拖动就是调裁切。
    private var photoDragLayer: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            guard let canvas = model.currentPlan?.canvasSize,
                                  let mapping = canvasMapping(
                                    canvas: canvas, viewport: proxy.size) else { return }
                            if !isDraggingPhoto {
                                isDraggingPhoto = true
                                let optionDown = NSEvent.modifierFlags.contains(.option)
                                let start = canvasPoint(
                                    from: value.startLocation, canvas: canvas, viewport: proxy.size)
                                // 起点落在哪张上，这一段拖动就只动那一张。
                                if !optionDown, let start,
                                   let tile = model.tileDrag(atCanvasPoint: start) {
                                    tileDrag = tile
                                } else if let start {
                                    photoDrag = model.photoDrag(atCanvasPoint: start)
                                }
                            }
                            let delta = CGSize(
                                width: value.translation.width / mapping.scale,
                                height: value.translation.height / mapping.scale)
                            if let tileDrag {
                                model.updateTileDrag(tileDrag, totalCanvasDelta: delta)
                            } else if let photoDrag {
                                model.updatePhotoDrag(photoDrag, totalCanvasDelta: delta)
                            }
                        }
                        .onEnded { _ in
                            photoDrag = nil
                            tileDrag = nil
                            isDraggingPhoto = false
                        })
                // 触控板捏合：缩放指到的那张小图。
                // 和拖动同时存在 —— 鼠标拖动挪位置，双指捏合缩放大小。
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            guard let canvas = model.currentPlan?.canvasSize else { return }
                            if tileScale == nil {
                                guard let start = canvasPoint(
                                    from: value.startLocation, canvas: canvas, viewport: proxy.size),
                                      let scale = model.beginTileScale(atCanvasPoint: start) else {
                                    return
                                }
                                tileScale = scale
                            }
                            guard let scale = tileScale else { return }
                            model.updateTileScale(scale, magnification: value.magnification)
                        }
                        .onEnded { _ in
                            tileScale = nil
                        })
        }
    }

    // MARK: - 通用控件

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(DS.Text.primaryEmphasis)
                .accessibilityAddTraits(.isHeader)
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
                Text(title).font(DS.Text.secondary)
                Spacer()
                Text(format(Double(value.wrappedValue)))
                    .font(DS.Text.caption)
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
            Text(title).font(DS.Text.secondary)
            Spacer()
            Stepper("", value: value, in: range)
                .labelsHidden()
            Text("\(value.wrappedValue)")
                .font(DS.Text.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)
        }
    }
}
