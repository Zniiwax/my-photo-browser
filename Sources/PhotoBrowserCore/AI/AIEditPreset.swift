import Foundation

/// 一个 AI 编辑玩法（预设）。
///
/// 12 个玩法来自《GPT-Image 2.5 的 12 种玩法》，但这里是**数据**而不是写死在界面里的字符串 ——
/// 加玩法、改提示词都只动这一份数据。
public struct AIEditPreset: Identifiable, Hashable, Sendable {

    /// 玩法分组。`allCases` 的顺序就是界面上的顺序。
    public enum Group: String, CaseIterable, Hashable, Sendable {
        /// 自由输入：没有预设提示词，用户从零写。
        case free
        /// 用户自己存下来的玩法。
        case mine
        case basic
        case creative
        case social

        public var title: String {
            switch self {
            case .free: return "自由"
            case .mine: return "我的玩法"
            case .basic: return "基础玩法"
            case .creative: return "创意出片"
            case .social: return "网感大片"
            }
        }
    }

    /// 这条玩法是哪来的。
    public enum Source: String, Hashable, Sendable {
        /// 随包分发的：文章里的 12 个 + 自由输入。
        case builtin
        /// 用户自己存下来的，躺在索引库里。
        case user
    }

    /// 改前 / 改后怎么看。
    ///
    /// 这不是审美选择，是**几何事实**：构图不变的两张图能叠起来滑动对比；
    /// 整体重新设计过的（明信片是横版带留白、海报是竖版拼贴）和原图根本对不上，
    /// 硬套滑块会错位 —— 所以由玩法自己声明，不让用户猜。
    public enum Compare: String, Hashable, Sendable {
        /// 构图不变，叠起来滑动对比。
        case wipe
        /// 整体重新设计，并排看。
        case sideBySide
        /// 不知道会不会改构图 —— 用户自己写的提示词就是这样，只能等出图才知道。
        case auto

        public var title: String {
            switch self {
            case .wipe: return "滑动对比"
            case .sideBySide: return "并排对比"
            case .auto: return "看情况"
            }
        }
    }

    /// 提示词里的可填空。
    public struct Slot: Identifiable, Hashable, Sendable {
        /// 同时是提示词里的占位符名字：`{{id}}`。
        public let id: String
        public let label: String
        public let placeholder: String
        /// 不填时用的值。默认值取自文章里的例子，所以什么都不改就等于照抄原文。
        public let defaultValue: String

        public init(id: String, label: String, placeholder: String, defaultValue: String) {
            self.id = id
            self.label = label
            self.placeholder = placeholder
            self.defaultValue = defaultValue
        }
    }

    /// 这个玩法要几张素材。
    public struct Input: Hashable, Sendable {
        public let minimum: Int
        public let maximum: Int
        /// 多图玩法里每张的角色，第 1 张排在最前面。
        public let roleHint: String?
        /// 每张的**短**角色名，界面上当小标签用（「底图」「素材」）。
        ///
        /// 不够用时最后一个会一直重复 —— 「第 1 张是底图，后面都是素材」就只写两个，
        /// 不用把 12 个都列一遍。
        public let roleTitles: [String]

        public init(
            minimum: Int,
            maximum: Int,
            roleHint: String? = nil,
            roleTitles: [String] = []
        ) {
            self.minimum = minimum
            self.maximum = maximum
            self.roleHint = roleHint
            self.roleTitles = roleTitles
        }

        /// 一张进、一张出。
        public static let single = Input(minimum: 1, maximum: 1)

        public var isMultiImage: Bool { maximum > 1 }

        public func supports(count: Int) -> Bool {
            count >= minimum && count <= maximum
        }

        /// 这一组实际会用几张：超过上限的部分不参与。
        public func materialCount(available: Int) -> Int {
            min(max(available, 0), maximum)
        }

        /// 还差几张才够用。
        public func shortfall(available: Int) -> Int {
            max(minimum - available, 0)
        }

        /// 有几张没参与（超出上限的那部分）。
        public func unusedCount(available: Int) -> Int {
            max(available - maximum, 0)
        }

        /// 第 `index` 张的角色名。没配角色就返回 nil。
        public func roleTitle(at index: Int) -> String? {
            guard !roleTitles.isEmpty, index >= 0 else { return nil }
            return roleTitles[min(index, roleTitles.count - 1)]
        }

        /// 「1 张」「2–12 张」。
        public var requirementText: String {
            minimum == maximum ? "\(minimum) 张" : "\(minimum)–\(maximum) 张"
        }
    }

    public let id: String
    public let name: String
    public let group: Group
    /// 一句话说明，放在名字下面。
    public let summary: String
    public let input: Input
    public let compare: Compare
    public let slots: [Slot]
    /// 提示词。`{{槽位 id}}` 会在运行时替换掉。
    public let prompt: String
    /// 用的时候要留意的（输出比例、参考图、来源里的注意事项）。
    public let note: String?
    public let source: Source

    public init(
        id: String,
        name: String,
        group: Group,
        summary: String,
        input: Input,
        compare: Compare,
        slots: [Slot] = [],
        prompt: String,
        note: String? = nil,
        source: Source = .builtin
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.summary = summary
        self.input = input
        self.compare = compare
        self.slots = slots
        self.prompt = prompt
        self.note = note
        self.source = source
    }

    public var isMultiImage: Bool { input.isMultiImage }

    public var isUserMade: Bool { source == .user }

    /// 自建玩法的 id。加前缀是为了永远不可能和内置的撞上。
    public static func makeUserID() -> String {
        "user-" + UUID().uuidString
    }

    /// 从提示词里取一句摘要 —— 自建玩法没有手写过 summary，而列表里空着一行很难看。
    public static func summary(fromPrompt prompt: String) -> String {
        let firstLine = prompt.split(separator: "\n", omittingEmptySubsequences: true)
            .first.map(String.init) ?? prompt
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 42 else { return trimmed }
        return String(trimmed.prefix(42)) + "…"
    }

    /// 带不带模板提示词。
    ///
    /// 只有「自由输入」是 false —— 它的提示词本来就是空的，等用户自己写。
    /// 界面靠这个判断「要不要显示『已手改 / 重套预设』」：对自由输入来说，
    /// 用户打的每一个字都是正文，不存在"偏离了预设"这回事。
    public var hasTemplate: Bool { !prompt.isEmpty }

    /// 槽位的默认值。
    public var defaultSlotValues: [String: String] {
        Dictionary(uniqueKeysWithValues: slots.map { ($0.id, $0.defaultValue) })
    }

    /// 把槽位填进提示词。
    ///
    /// 空值回落到默认值 —— 用户把输入框清空，不该得到一句断掉的提示词。
    public func resolvedPrompt(values: [String: String]) -> String {
        var text = prompt
        for slot in slots {
            let raw = values[slot.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let value = raw.isEmpty ? slot.defaultValue : raw
            text = text.replacingOccurrences(of: "{{\(slot.id)}}", with: value)
        }
        return text
    }

    /// 还没被替换掉的占位符名字。正常应该永远是空的（单测会盯着这一点）。
    public func unresolvedPlaceholders(in text: String) -> [String] {
        var found: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "{{"), let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) {
            found.append(String(rest[open.upperBound..<close.lowerBound]))
            rest = rest[close.upperBound...]
        }
        return found
    }
}
