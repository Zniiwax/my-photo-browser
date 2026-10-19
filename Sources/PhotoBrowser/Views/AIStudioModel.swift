import SwiftUI
import AppKit
import PhotoBrowserCore

/// AI 编辑工作台的状态。
///
/// 这一版（P0）刻意**不做出图**：出图模型还没接上。所以这里跑通的是
/// 「选玩法 → 填参数 → 得到最终提示词 → 复制走」这一整条链路，
/// 出图那个按钮负责把「还没接模型」如实说出来，而不是做个点了没反应的假按钮。
@MainActor
final class AIStudioModel: ObservableObject {

    /// 这批照片怎么用。两种契约的输出完全不同，所以左栏长得也不一样：
    /// 逐张 = 队列（N 进 N 出）；合成一组 = 素材（N 进 1 出，顺序决定谁是「图一」）。
    enum StackMode: String, CaseIterable, Identifiable {
        case perPhoto
        case combined

        var id: String { rawValue }

        var title: String {
            switch self {
            case .perPhoto: return "逐张"
            case .combined: return "合成一组"
            }
        }
    }

    /// 待处理的照片。数组顺序就是队列顺序。
    @Published private(set) var items: [MediaItem]
    /// 中间在看第几张。
    @Published var currentIndex = 0

    @Published private(set) var mode: StackMode

    @Published private(set) var presetID: String
    @Published private(set) var slotValues: [String: String] = [:]
    /// 真正会被复制出去的那段文字。用户可以随便改。
    @Published var promptText = ""
    /// 一次性提示（「已复制」这类）。
    @Published var status: String?

    /// 用户自己存的玩法，从索引库读出来。
    @Published private(set) var userPresets: [AIEditPreset] = []

    /// 展开了哪几组玩法。
    ///
    /// 默认只展开当前选中的那一组：13 个玩法连名字带说明全铺开，会把下面的提示词框
    /// 一路挤到屏幕外，而那才是用户真正要改的东西。
    @Published private(set) var expandedGroups: Set<AIEditPreset.Group>

    let providers: AIProviderSet
    /// 存玩法要走它。
    private let catalog: MediaCatalog?
    private let persistence: AppPersistence

    init(
        items: [MediaItem],
        presetID: String? = nil,
        providers: AIProviderSet = .unconfigured,
        catalog: MediaCatalog? = nil,
        persistence: AppPersistence = .shared
    ) {
        self.items = items
        self.providers = providers
        self.catalog = catalog
        self.persistence = persistence
        // 预选玩法：指定的那个，否则用库给的默认（哪个当默认、为什么，见 Core 里的注释）。
        let preset = AIEditPresetLibrary.preset(id: presetID) ?? AIEditPresetLibrary.defaultPreset
        self.presetID = preset.id
        self.slotValues = preset.defaultSlotValues
        self.promptText = preset.resolvedPrompt(values: preset.defaultSlotValues)
        self.userPresets = catalog?.aiPresets() ?? []
        // 玩法要多图就直接进「合成一组」。
        self.mode = preset.isMultiImage ? .combined : .perPhoto
        // 用户折叠过就照他的来；没动过就只展开选中的那一组。
        if let stored = persistence.aiExpandedPresetGroups {
            self.expandedGroups = Set(stored.compactMap(AIEditPreset.Group.init(rawValue:)))
        } else {
            self.expandedGroups = [preset.group]
        }
    }

    // MARK: - 派生

    /// 内置的 + 自己存的。界面上看到的就是这一份。
    var allPresets: [AIEditPreset] { AIEditPresetLibrary.builtin + userPresets }

    var preset: AIEditPreset {
        allPresets.first { $0.id == presetID } ?? AIEditPresetLibrary.defaultPreset
    }

    var currentItem: MediaItem? {
        items.indices.contains(currentIndex) ? items[currentIndex] : nil
    }

    var countSummary: String {
        if isCombined {
            return "\(materialItems.count) 张合成一张"
        }
        return items.count == 1 ? "1 张照片" : "\(items.count) 张照片 · 逐张处理"
    }

    // MARK: - 逐张 / 合成一组

    var isCombined: Bool { mode == .combined }

    /// 玩法本身要求多张时，开关就锁在「合成一组」——那是这个玩法的定义，不是偏好。
    var isModeLocked: Bool { preset.isMultiImage }

    func setMode(_ newValue: StackMode) {
        guard !isModeLocked else { return }
        mode = newValue
    }

    /// 合成一组时，真正会交给模型的那几张。超出的部分**不参与**，界面上会写明有几张没上。
    ///
    /// 只有多图玩法按它自己的上限截（演唱会只要 2 张，多给就用前 2 张）；
    /// 别的玩法不截 —— 「我选中的这些都算一组」比"悄悄砍到 1 张"符合直觉，
    /// 想少给就自己在列表里去掉几张。
    var materialItems: [MediaItem] {
        let limit = preset.isMultiImage ? preset.input.materialCount(available: items.count) : items.count
        return Array(items.prefix(limit))
    }

    /// 有几张没参与。
    var unusedCount: Int {
        preset.isMultiImage ? preset.input.unusedCount(available: items.count) : 0
    }

    /// 还差几张才够。
    var shortfallCount: Int { preset.input.shortfall(available: items.count) }

    /// 这次会出几张成品。
    var outputCount: Int { isCombined ? 1 : items.count }

    var promptCharacterCount: Int { promptText.count }

    var isPromptEmpty: Bool {
        promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 用户是不是把提示词改过了（和「预设 + 参数」填出来的不一样）。
    ///
    /// 「自由输入」永远返回 false：那一栏本来就是空白的，用户打的字就是正文，
    /// 不存在"偏没偏离预设"；要是这里返回 true，界面会冒出一个「重套预设」，
    /// 一点就把人写的东西清空了。
    var isPromptEdited: Bool {
        guard preset.hasTemplate else { return false }
        return promptText != preset.resolvedPrompt(values: slotValues)
    }

    /// 现在为什么不能出图。一次把该说的都说出来，别让用户改一处、再撞一次墙。
    var runBlockedReasons: [String] {
        var reasons: [String] = []
        if !providers.canEditImages {
            reasons.append(providers.image.availability.reason ?? "还没接入出图模型")
        }
        // 张数不够是第二种拦法：玩法要 2–12 张，手里只有 1 张就没法出图。
        if isCombined, shortfallCount > 0 {
            reasons.append("要一次给 \(preset.input.requirementText)素材，现在还差 \(shortfallCount) 张")
        }
        return reasons
    }

    var canRun: Bool { runBlockedReasons.isEmpty }

    // MARK: - 玩法与参数

    func select(preset newValue: AIEditPreset) {
        presetID = newValue.id
        slotValues = newValue.defaultSlotValues
        promptText = newValue.resolvedPrompt(values: newValue.defaultSlotValues)
        // 换玩法就按玩法说的来：要多图的切过去，单图的切回逐张。
        // 想在自由输入里玩多图，切完再自己拨一下开关就行。
        mode = newValue.isMultiImage ? .combined : .perPhoto
        status = nil
    }

    func presets(in group: AIEditPreset.Group) -> [AIEditPreset] {
        allPresets.filter { $0.group == group }
    }

    // MARK: - 分组折叠

    func isExpanded(_ group: AIEditPreset.Group) -> Bool {
        expandedGroups.contains(group)
    }

    func toggleGroup(_ group: AIEditPreset.Group) {
        if expandedGroups.contains(group) {
            expandedGroups.remove(group)
        } else {
            expandedGroups.insert(group)
        }
        persistence.aiExpandedPresetGroups = expandedGroups.map(\.rawValue).sorted()
    }

    // MARK: - 存成玩法

    /// 现在这段提示词能不能存下来；能的话，是新建一条还是覆盖已有的那条。
    enum SaveAction: Equatable {
        case create
        case update(String)
    }

    /// 什么时候给「存为玩法」：
    ///
    /// - 自由输入写了东西 —— 这是最主要的一种，写完就该能留下来；
    /// - 内置玩法被改过 —— 调好的美颜提示词也是资产；
    /// - 自己存的那条被改过 —— 那就是「保存修改」，覆盖回去，不是又存一份；
    /// - 其余情况不给：原样不动地再存一遍只会造出一堆一样的条目。
    var saveAction: SaveAction? {
        guard !isPromptEmpty else { return nil }
        if preset.isUserMade {
            return isPromptEdited ? .update(preset.id) : nil
        }
        return (isPromptEdited || !preset.hasTemplate) ? .create : nil
    }

    /// 新建时的默认名字。拿提示词开头几个字，总比让用户对着空框想名字强。
    var suggestedPresetName: String {
        let summary = AIEditPreset.summary(fromPrompt: promptText)
        return summary.isEmpty ? "我的玩法" : summary
    }

    @discardableResult
    func savePreset(name: String, updating existingID: String? = nil) -> AIEditPreset? {
        guard let catalog else {
            status = "索引库打不开，存不了玩法"
            return nil
        }
        do {
            let saved = try catalog.saveAIPreset(
                id: existingID ?? AIEditPreset.makeUserID(),
                name: name,
                prompt: promptText,
                compare: .auto)
            userPresets = catalog.aiPresets()
            // 存完就切到刚存的那条，用户能立刻看到它在哪。
            presetID = saved.id
            slotValues = [:]
            promptText = saved.prompt
            status = existingID == nil ? "存好了，在「我的玩法」里" : "改好了"
            return saved
        } catch {
            status = error.localizedDescription
            return nil
        }
    }

    /// 改名。只动名字，不碰提示词 —— 用户可能正在旁边改那段文字。
    func rename(_ target: AIEditPreset, to name: String) {
        guard let catalog else { return }
        do {
            try catalog.saveAIPreset(
                id: target.id,
                name: name,
                prompt: target.prompt,
                compare: target.compare)
            userPresets = catalog.aiPresets()
            status = "改好了"
        } catch {
            status = error.localizedDescription
        }
    }

    func deletePreset(_ target: AIEditPreset) {
        guard let catalog else { return }
        do {
            try catalog.deleteAIPreset(id: target.id)
            userPresets = catalog.aiPresets()
            // 删的正好是当前选中的那条，就退回默认玩法，别让界面停在一条不存在的玩法上。
            if presetID == target.id {
                select(preset: AIEditPresetLibrary.defaultPreset)
            }
            status = "删掉了「\(target.name)」"
        } catch {
            status = error.localizedDescription
        }
    }

    func slotValue(_ slot: AIEditPreset.Slot) -> String {
        slotValues[slot.id] ?? slot.defaultValue
    }

    /// 改参数会**重新生成**提示词 —— 手改过的内容会被覆盖，界面上有这句话。
    func setSlot(_ slot: AIEditPreset.Slot, value: String) {
        slotValues[slot.id] = value
        promptText = preset.resolvedPrompt(values: slotValues)
    }

    /// 把提示词退回「预设 + 参数」填出来的样子。
    func resetPromptToPreset() {
        guard preset.hasTemplate else { return }
        promptText = preset.resolvedPrompt(values: slotValues)
    }

    // MARK: - 队列

    var canGoPrevious: Bool { currentIndex > 0 }
    var canGoNext: Bool { currentIndex < items.count - 1 }
    /// 删到不够用就不给删了：逐张模式至少留 1 张，合成一组要留够下限。
    var canRemoveFromQueue: Bool {
        isCombined ? items.count > preset.input.minimum : items.count > 1
    }

    func select(index: Int) {
        guard items.indices.contains(index) else { return }
        currentIndex = index
    }

    func step(_ offset: Int) {
        select(index: currentIndex + offset)
    }

    func remove(itemID: String) {
        guard canRemoveFromQueue,
              let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items.remove(at: index)
        currentIndex = min(currentIndex, items.count - 1)
    }

    /// 素材拖拽排序。列表里只有"参与的那几张"，而它们正好是数组的前缀，
    /// 所以直接把下标交给数组就行。
    func moveMaterials(from source: IndexSet, to destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
    }

    // MARK: - 复制

    /// P0 唯一的出口：把提示词拿走，到 ChatGPT / 即梦里自己用。
    func copyPrompt() {
        guard !isPromptEmpty else {
            status = "提示词是空的"
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(clipboardText, forType: .string)
        status = isCombined && materialItems.count > 1
            ? "已复制（连 \(materialItems.count) 张图的对应关系一起）"
            : "已复制。到 ChatGPT / 即梦里配上照片就能用"
    }

    /// 复制出去的那段文字。
    ///
    /// 合成一组时要**带上文件对应关系**：提示词里写的是「图一」「图二」，
    /// 而用户手里是一堆文件名，不给对应关系就得自己数。
    var clipboardText: String {
        guard isCombined, materialItems.count > 1 else { return promptText }

        let listed = min(materialItems.count, Self.clipboardFileListLimit)
        var lines = ["", "——", "这次一起交给模型的 \(materialItems.count) 张（按左栏顺序）："]
        for index in 0..<listed {
            lines.append("\(Self.chineseNumber(index + 1)) = \(materialItems[index].fileName)")
        }
        if listed < materialItems.count {
            lines.append("…… 还有 \(materialItems.count - listed) 张，顺序接着往下排。")
        }
        return promptText + "\n" + lines.joined(separator: "\n")
    }

    /// 清单最多列几张。四十张以上列出来是噪音，正文里的「图一」「图二」本来就指望不上。
    private static let clipboardFileListLimit = 20

    /// 图一 / 图二 …… 图十 / 图十一（和预设提示词里的说法一致）。
    static func chineseNumber(_ value: Int) -> String {
        let digits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        guard value > 0 else { return "图零" }
        if value < 10 { return "图" + digits[value] }
        if value == 10 { return "图十" }
        if value < 20 { return "图十" + digits[value - 10] }
        if value < 100 {
            let tens = value / 10
            let ones = value % 10
            return "图" + digits[tens] + "十" + (ones == 0 ? "" : digits[ones])
        }
        return "图 \(value)"
    }
}
