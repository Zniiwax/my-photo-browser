import SwiftUI
import PhotoBrowserCore

/// AI 编辑工作台：左边是待处理的队列，中间是照片，右边是玩法与提示词。
///
/// 现在这一版是 **P0** —— 出图模型还没接上，所以它实际能做完的事是
/// 「选玩法 → 填参数 → 拿到最终提示词 → 复制去 ChatGPT / 即梦用」。
/// 「出图」按钮如实置灰并写明原因，而不是一个点了没反应的假按钮。
struct AIStudioView: View {
    @ObservedObject var state: AppState
    @StateObject private var model: AIStudioModel
    @Environment(\.dismiss) private var dismiss
    /// 尺寸和排版面板共用一个算法：sheet 必须给定尺寸，否则 ScrollView 会以为
    /// 自己有整块视口，实际只露出一半，滚轮滚它纹丝不动。
    private let sheetSize = LayoutStudioView.preferredSheetSize()

    /// 要弹的那个「起名字」对话框是哪一种。三件事共用一个 alert ——
    /// 同一个视图上挂好几个 alert，实际只有一个能生效。
    private enum NamePromptKind: Equatable {
        case saveNew
        case saveUpdate(String)
        case rename(AIEditPreset)
    }

    @State private var namePrompt: NamePromptKind?
    @State private var nameDraft = ""
    /// 等着确认删除的那条自建玩法。
    @State private var pendingDelete: AIEditPreset?
    @State private var hoveredPresetID: String?

    init(state: AppState, request: AIStudioRequest) {
        self.state = state
        _model = StateObject(wrappedValue: AIStudioModel(
            items: request.items,
            presetID: request.presetID,
            catalog: request.catalog))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                batchColumn
                    .frame(width: 236)
                Divider()
                previewPane
                    .frame(maxWidth: .infinity)
                Divider()
                optionsPane
                    .frame(width: 288)
            }
        }
        .frame(minWidth: 1020, minHeight: 640)
        .frame(width: sheetSize.width, height: sheetSize.height)
        .alert(alertTitle, isPresented: namePromptPresented, presenting: namePrompt) { kind in
            TextField("玩法名", text: $nameDraft)
            Button("取消", role: .cancel) { namePrompt = nil }
            Button("保存") { commit(kind) }
        } message: { kind in
            Text(alertMessage(kind))
        }
    }

    // MARK: - 起名字的那点事

    private var namePromptPresented: Binding<Bool> {
        Binding(
            get: { namePrompt != nil },
            set: { if !$0 { namePrompt = nil } })
    }

    private var alertTitle: String {
        switch namePrompt {
        case .saveNew, .saveUpdate: return "存为玩法"
        case .rename: return "重命名"
        case nil: return ""
        }
    }

    private func alertMessage(_ kind: NamePromptKind) -> String {
        switch kind {
        case .saveNew:
            return "存好之后会出现在「我的玩法」里，以后选中照片就能直接点。"
        case .saveUpdate:
            return "会用输入框里现在的提示词覆盖这条玩法。"
        case .rename:
            return "只改名字，提示词不动。"
        }
    }

    private func commit(_ kind: NamePromptKind) {
        switch kind {
        case .saveNew:
            model.savePreset(name: nameDraft)
        case .saveUpdate(let id):
            model.savePreset(name: nameDraft, updating: id)
        case .rename(let preset):
            model.rename(preset, to: nameDraft)
        }
        namePrompt = nil
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("AI 编辑 · \(model.preset.name)")
                    .font(DS.Text.title)
                Text(headerSubtitle)
                    .font(DS.Text.primary)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let status = model.status {
                Text(status)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button("完成") {
                state.closeAIStudio()
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(.bar)
    }

    /// 没接出图模型时，与其说「成品不保存」，不如直接告诉用户现在能干什么。
    private var headerSubtitle: String {
        if model.canRun {
            return "\(model.countSummary) · 结果不落盘，导出前关掉就没了"
        }
        return "\(model.countSummary) · 先改好提示词，复制到 ChatGPT / 即梦里用"
    }

    // MARK: - 左：这批照片

    /// 左栏的形状跟着「逐张 / 合成一组」变 —— 因为这两种契约的**输出**根本不同，
    /// 用同一个列表糊过去就会出现"选了 3 张、它说多图、却像要出 3 张"这种自相矛盾。
    private var batchColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("这批照片")
                    .font(DS.Text.secondaryEmphasis)
                Text("\(model.items.count)")
                    .font(DS.Text.secondaryNumber)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Picker("", selection: modeBinding) {
                ForEach(AIStudioModel.StackMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.isModeLocked)
            .help(model.isModeLocked
                  ? "这个玩法要一次给 \(model.preset.input.requirementText)素材，不能逐张处理"
                  : "逐张：每张各出一张；合成一组：这几张一起出一张")
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            Text(modeExplanation)
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            List {
                ForEach(Array(model.materialItems.enumerated()), id: \.element.id) { position, item in
                    batchRow(position: position, item: item)
                        .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                }
                .onMove { source, destination in
                    model.moveMaterials(from: source, to: destination)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            Divider()

            Text(footerNote)
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
        .background(DS.Surface.panel)
    }

    private var modeBinding: Binding<AIStudioModel.StackMode> {
        Binding(get: { model.mode }, set: { model.setMode($0) })
    }

    private var modeExplanation: String {
        if model.isCombined {
            if model.isModeLocked {
                return "这个玩法要一次给 \(model.preset.input.requirementText) —— 顺序就是提示词里的「图一」「图二」。"
            }
            return "这几张一起交给模型，出 1 张。顺序就是提示词里的「图一」「图二」。"
        }
        return "按这个顺序逐张处理，每张各出一张。"
    }

    private var footerNote: String {
        if model.isCombined {
            if model.shortfallCount > 0 {
                return "还差 \(model.shortfallCount) 张才够这个玩法用。"
            }
            var text = "这 \(model.materialItems.count) 张一起交给模型，出 1 张。"
            if model.unusedCount > 0 {
                text += "另外 \(model.unusedCount) 张没参与，可以去掉。"
            }
            return text
        }
        return "都还在排队 —— 接上出图模型后，这里会逐张显示进度和成败。"
    }

    /// 一行素材 / 一张待处理照片。差别只在第二行的字：队列写状态，素材写角色。
    private func batchRow(position: Int, item: MediaItem) -> some View {
        let isCurrent = !model.isCombined && position == model.currentIndex
        return HStack(spacing: 8) {
            Text(Self.circled(position + 1))
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)

            AISourceThumbnail(item: item, maxPixelSize: 96)
                .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(DS.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.isCombined
                     ? (model.preset.input.roleTitle(at: position) ?? "素材")
                     : "排队中")
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if model.canRemoveFromQueue {
                Button {
                    model.remove(itemID: item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(DS.Text.glyph)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(model.isCombined ? "从这一组里去掉" : "从这一批里去掉")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .fill(isCurrent ? DS.Surface.selected : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !model.isCombined else { return }
            model.select(index: position)
        }
    }

    private static let circledNumbers: [Character] = Array("①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳")

    /// 序号。用圈码是为了和提示词里的「图一」「图二」一眼对上。
    private static func circled(_ number: Int) -> String {
        guard number >= 1, number <= circledNumbers.count else { return "\(number)" }
        return String(circledNumbers[number - 1])
    }

    // MARK: - 中：照片与对比区

    private var previewPane: some View {
        VStack(spacing: 0) {
            ZStack {
                DS.Surface.canvas
                if model.isCombined {
                    materialPreview
                } else if let item = model.currentItem {
                    AISourcePreview(item: item)
                } else {
                    Text("这一批里没有照片")
                        .font(DS.Text.primary)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            comparePlaceholder
            // 「第 n / N 张」那套翻页只在逐张模式下有意义：合成一组时中间是整组，没有"当前这张"。
            if !model.isCombined {
                Divider()
                previewFooter
            }
        }
    }

    /// 合成一组时，中间不再摆一张大图 —— 那会让人以为"改的就是这一张"。
    /// 摆成带序号的一版，和提示词里的「图一」「图二」对上。
    private var materialPreview: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 128, maximum: 200), spacing: 10)],
                spacing: 10
            ) {
                ForEach(Array(model.materialItems.enumerated()), id: \.element.id) { position, item in
                    VStack(alignment: .leading, spacing: 4) {
                        AISourceThumbnail(item: item, maxPixelSize: 512)
                            .frame(maxWidth: .infinity)
                            .frame(height: 92)
                            .clipped()
                            .clipShape(RoundedRectangle(
                                cornerRadius: DS.Radius.small, style: .continuous))

                        HStack(spacing: 4) {
                            Text(Self.circled(position + 1))
                                .font(DS.Text.captionEmphasis)
                            Text(model.preset.input.roleTitle(at: position) ?? item.fileName)
                                .font(DS.Text.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(24)
        }
    }

    /// 对比区先摆在这里，把「待会儿长什么样」讲清楚。
    ///
    /// 用哪种对比是玩法决定的：构图不变才能叠起来滑动；重新排版过的（明信片、海报）
    /// 输出比例都变了，只能并排 —— 这件事由预设声明，不让用户猜。
    private var comparePlaceholder: some View {
        HStack(spacing: 10) {
            Image(systemName: model.preset.compare == .wipe
                  ? "rectangle.lefthalf.inset.filled"
                  : "rectangle.split.2x1")
                .font(DS.Text.iconLarge)
                .foregroundStyle(.tertiary)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(model.preset.compare.title)会出现在这里")
                    .font(DS.Text.primaryEmphasis)
                Text(compareExplanation)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Text("待接出图模型")
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var compareExplanation: String {
        // 按 compare 分，不要按"有没有模板"分：用户自建的玩法有模板，
        // 但它的 compare 也是 .auto（自己写的提示词，改不改构图看不出来）。
        switch model.preset.compare {
        case .auto:
            // 自由输入和自建玩法都属于这一档：写"去掉背景路人"构图不变，
            // 写"做成明信片"比例就变了，只能等出图才知道。
            return "这条玩法不好预判：构图没变就叠起来滑动看，比例变了就并排看"
        case .wipe:
            return "这个玩法不动构图，改前改后能叠在一起拖着看"
        case .sideBySide:
            return "这个玩法会重新排版，输出比例和原图不一样，只能并排看"
        }
    }

    private var previewFooter: some View {
        HStack(spacing: 10) {
            Button {
                model.step(-1)
            } label: {
                Image(systemName: "chevron.left").font(DS.Text.icon)
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoPrevious)
            .help("上一张")

            Text("\(model.currentIndex + 1) / \(model.items.count)")
                .font(DS.Text.primaryNumber)
                .foregroundStyle(.secondary)

            Button {
                model.step(1)
            } label: {
                Image(systemName: "chevron.right").font(DS.Text.icon)
            }
            .buttonStyle(.plain)
            .disabled(!model.canGoNext)
            .help("下一张")

            Spacer(minLength: 0)

            if let item = model.currentItem {
                Text(item.fileName)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
    }

    // MARK: - 右：玩法与提示词

    private var optionsPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    presetSection
                    if !model.preset.slots.isEmpty {
                        slotSection
                    }
                    promptSection
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }

            Divider()
            actionBar
        }
        .background(DS.Surface.panel)
        .confirmationDialog(
            pendingDelete.map { "删掉「\($0.name)」？" } ?? "",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = pendingDelete { model.deletePreset(target) }
                pendingDelete = nil
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("这条玩法是你自己存的，删了就没了。")
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(DS.Text.secondaryEmphasis)
            .foregroundStyle(.secondary)
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            sectionTitle("玩法")

            ForEach(AIEditPreset.Group.allCases, id: \.self) { group in
                groupHeader(group)
                groupBody(group)
            }
        }
    }

    /// 分组标题就是折叠开关。收起状态也看得出选中的玩法在不在这一组里 ——
    /// 不然折起来之后，"我现在用的是哪个"就没地方看了。
    private func groupHeader(_ group: AIEditPreset.Group) -> some View {
        let isExpanded = model.isExpanded(group)
        let presets = model.presets(in: group)
        let holdsSelection = presets.contains { $0.id == model.presetID }
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { model.toggleGroup(group) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(DS.Text.glyph)
                    .frame(width: 10)
                Text(group.title)
                    .font(DS.Text.captionEmphasis)
                Text("\(presets.count)")
                    .font(DS.Text.captionNumber)
                if holdsSelection, !isExpanded {
                    Image(systemName: "checkmark")
                        .font(DS.Text.glyph)
                        .foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .help(isExpanded ? "收起「\(group.title)」" : "展开「\(group.title)」")
    }

    @ViewBuilder
    private func groupBody(_ group: AIEditPreset.Group) -> some View {
        if model.isExpanded(group) {
            let presets = model.presets(in: group)
            if presets.isEmpty {
                Text(group == .mine
                     ? "还没有自己的玩法 —— 在「自由输入」里写好，再点「存为玩法」。"
                     : "这一组还没有内容。")
                    .font(DS.Text.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(presets) { preset in
                    presetRow(preset)
                }
            }
        }
    }

    private func presetRow(_ preset: AIEditPreset) -> some View {
        let isSelected = preset.id == model.presetID
        // 结构上要注意：整行**不能**用一个 Button 包起来再把「删」按钮塞进它的 label ——
        // 按钮套按钮在 SwiftUI 里点不准。所以这里是「一个 Button（名字+说明）+ 一列旁挂的图标」，
        // 两者是兄弟节点。也别改成 onTapGesture：那样这一行就不再是无障碍按钮了，
        // 读屏用户点不动，AX 树里整列会塌成一坨文本。
        return HStack(alignment: .top, spacing: 6) {
            Button {
                model.select(preset: preset)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(preset.name)
                        .font(DS.Text.primary)
                    Text(preset.summary)
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .trailing, spacing: 2) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DS.Text.glyph)
                        .foregroundStyle(Color.accentColor)
                }
                if preset.isMultiImage {
                    Text("多图")
                        .font(DS.Text.caption)
                        .foregroundStyle(.orange)
                }
                if preset.isUserMade, hoveredPresetID == preset.id {
                    Button {
                        pendingDelete = preset
                    } label: {
                        Image(systemName: "xmark")
                            .font(DS.Text.glyph)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("删掉这条玩法")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                .fill(isSelected ? DS.Surface.selected : Color.clear))
        .onHover { hovering in
            guard preset.isUserMade else { return }
            if hovering {
                hoveredPresetID = preset.id
            } else if hoveredPresetID == preset.id {
                hoveredPresetID = nil
            }
        }
        .contextMenu {
            if preset.isUserMade {
                Button("重命名…") {
                    nameDraft = preset.name
                    namePrompt = .rename(preset)
                }
                Button("删除", role: .destructive) { pendingDelete = preset }
            }
        }
        .help(presetHelp(preset))
    }

    private func presetHelp(_ preset: AIEditPreset) -> String {
        var parts = ["要 \(preset.input.requirementText)素材"]
        if let role = preset.input.roleHint { parts.append(role) }
        parts.append(preset.compare.title)
        return parts.joined(separator: " · ")
    }

    private var slotSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("参数")

            ForEach(model.preset.slots) { slot in
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.label)
                        .font(DS.Text.caption)
                        .foregroundStyle(.secondary)
                    TextField(slot.placeholder, text: Binding(
                        get: { model.slotValue(slot) },
                        set: { model.setSlot(slot, value: $0) }))
                        .textFieldStyle(.roundedBorder)
                        .font(DS.Text.primary)
                }
            }

            Text("改参数会按预设重新生成下面的提示词。")
                .font(DS.Text.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                sectionTitle("提示词")
                Spacer(minLength: 0)
                if model.isPromptEdited {
                    Text("已手改")
                        .font(DS.Text.caption)
                        .foregroundStyle(Color.accentColor)
                    Button("重套预设") { model.resetPromptToPreset() }
                        .buttonStyle(.link)
                        .font(DS.Text.caption)
                        .help("丢掉手改的内容，回到预设填出来的提示词")
                }
            }

            // 空输入框看起来像坏了，所以「自由输入」这种空白起步的状态必须有一句提示。
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.promptText)
                    .font(DS.Text.primary)
                    .scrollContentBackground(.hidden)

                if model.promptText.isEmpty {
                    Text(promptPlaceholder)
                        .font(DS.Text.primary)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 170)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                    .fill(DS.Surface.card))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
                    .strokeBorder(DS.Surface.border))

            HStack(spacing: 6) {
                Text("\(model.promptCharacterCount) 字")
                    .font(DS.Text.captionNumber)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(model.preset.input.requirementText)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
            }

            // 这段提示词值得留下来时才出现：自由输入写了字、或者预设被改动过。
            if let action = model.saveAction {
                Button {
                    nameDraft = action == .create ? model.suggestedPresetName : model.preset.name
                    namePrompt = action == .create ? .saveNew : .saveUpdate(model.preset.id)
                } label: {
                    Label(action == .create ? "存为玩法" : "保存修改", systemImage: "bookmark")
                        .font(DS.Text.caption)
                }
                .buttonStyle(.link)
                .help(action == .create
                      ? "把这段提示词存成自己的玩法，以后选中照片直接点"
                      : "用现在的提示词覆盖这条玩法")
            }

            if let note = model.preset.note {
                Text(note)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let role = model.preset.input.roleHint {
                Text(role)
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var promptPlaceholder: String {
        model.preset.hasTemplate
            ? "提示词是空的"
            : "直接写你想怎么改这张照片。比如：把背景里的路人去掉，天空调成黄昏"
    }

    // MARK: - 右下：动作

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.copyPrompt()
            } label: {
                Label("复制提示词", systemImage: "doc.on.doc")
                    .font(DS.Text.primaryEmphasis)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .disabled(model.isPromptEmpty)
            .help("拿去 ChatGPT / 即梦里配这张照片用")

            Button("出图") { }
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(true)

            ForEach(model.runBlockedReasons, id: \.self) { reason in
                Text("· \(reason)")
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.canRun {
                Text("现在先用上面那个按钮：复制走，到 ChatGPT / 即梦里配照片出图。")
                    .font(DS.Text.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

/// 工作台里的源图缩略。
private struct AISourceThumbnail: View {
    let item: MediaItem
    let maxPixelSize: CGFloat

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(DS.Surface.card)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo")
                    .font(DS.Text.glyph)
                    .foregroundStyle(.tertiary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        .task(id: item.id) {
            image = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: maxPixelSize)
        }
        .help(item.fileName)
    }
}

/// 中间那张源图。只是给人看和对照的，不参与出图 —— 真出图时由 provider 自己读原文件。
private struct AISourcePreview: View {
    let item: MediaItem

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(24)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: item.id) {
            image = nil
            image = await ThumbnailProvider.shared.thumbnail(for: item.url, maxPixelSize: 2048)
        }
    }
}
