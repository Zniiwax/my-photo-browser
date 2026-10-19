import XCTest
@testable import PhotoBrowserCore

/// 玩法库是**数据**，所以最容易出的错不是崩溃，而是「悄悄错了」：
/// 槽位声明了却没用在提示词里、提示词里写了个不存在的 `{{槽位}}`、
/// 少收了一个玩法。这些都不会编译报错，只能靠测试盯着。
final class AIEditPresetTests: XCTestCase {

    private var all: [AIEditPreset] { AIEditPresetLibrary.builtin }
    /// 带模板的那些 —— 文章里的玩法都在这里，「自由输入」不在。
    private var playbooks: [AIEditPreset] { all.filter(\.hasTemplate) }

    func testLibraryIsTwelvePlaybooksPlusFreeform() {
        XCTAssertEqual(all.count, 13)
        XCTAssertEqual(playbooks.count, 12, "文章里的 12 个玩法")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "id 不能重复")
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "名字不能重复")
    }

    func testFreeformEntryIsFirstAndHasNoPreset() {
        let free = all.first { $0.group == .free }
        XCTAssertEqual(free?.id, "free")
        XCTAssertEqual(all.first?.group, .free, "自由输入排在列表最前面")
        XCTAssertFalse(free!.hasTemplate, "自由输入不该带预设提示词")
        XCTAssertTrue(free!.prompt.isEmpty)
        XCTAssertTrue(free!.slots.isEmpty)
        XCTAssertEqual(free!.resolvedPrompt(values: [:]), "", "空起步就是空，别兜底出一句话")
        XCTAssertEqual(free!.compare, .auto, "自己写的提示词，改不改构图只能等出图才知道")
    }

    func testGroupsCoverEverySectionInOrder() {
        // 内置里：自由 1 个、我的玩法 0 个（那是用户存的）、
        // 文章的三段：基础 3 个、创意出片 5 个、网感大片 4 个。
        let counts = AIEditPreset.Group.allCases.map { group in
            all.filter { $0.group == group }.count
        }
        XCTAssertEqual(counts, [1, 0, 3, 5, 4])

        // 界面上是按数组顺序排的，所以分组必须也是连续的，不能穿插。
        let groupOrder = AIEditPreset.Group.allCases
        let positions = all.map { groupOrder.firstIndex(of: $0.group)! }
        XCTAssertEqual(positions, positions.sorted(), "玩法要按分组连续排列")
    }

    func testBuiltinsAreAllBuiltinSourced() {
        XCTAssertTrue(all.allSatisfy { $0.source == .builtin })
        XCTAssertTrue(all.allSatisfy { !$0.isUserMade })
    }

    func testUserMadePresetIDsCannotCollideWithBuiltins() {
        let id = AIEditPreset.makeUserID()
        XCTAssertTrue(id.hasPrefix("user-"))
        XCTAssertNil(AIEditPresetLibrary.preset(id: id), "自建玩法的 id 不该撞上内置的")
    }

    func testSummaryFallsBackToTheFirstLine() {
        XCTAssertEqual(AIEditPreset.summary(fromPrompt: "第一行\n第二行"), "第一行")
        XCTAssertEqual(AIEditPreset.summary(fromPrompt: "  两边有空格  "), "两边有空格")
        let long = String(repeating: "长", count: 60)
        XCTAssertEqual(AIEditPreset.summary(fromPrompt: long).count, 43, "太长要截断并加省略号")
    }

    func testEveryPlaybookIsUsable() {
        for preset in playbooks {
            XCTAssertFalse(preset.name.isEmpty, preset.id)
            XCTAssertFalse(preset.summary.isEmpty, preset.id)
            XCTAssertGreaterThanOrEqual(preset.input.minimum, 1, preset.id)
            XCTAssertGreaterThanOrEqual(preset.input.maximum, preset.input.minimum, preset.id)
        }
    }

    func testDefaultPresetIsAPlaybookNotTheBlankOne() {
        // 默认得落在有内容的玩法上，否则工作台一打开就是一张白纸。
        let preset = AIEditPresetLibrary.defaultPreset
        XCTAssertTrue(preset.hasTemplate)
        XCTAssertFalse(preset.isMultiImage)
        XCTAssertEqual(preset.id, "clear-crowd")
    }

    func testPresetLookupByIdIgnoresUnknown() {
        XCTAssertEqual(AIEditPresetLibrary.preset(id: "postcard")?.name, "景点明信片")
        XCTAssertNil(AIEditPresetLibrary.preset(id: "does-not-exist"))
        XCTAssertNil(AIEditPresetLibrary.preset(id: nil))
    }

    func testMultiImagePresetsExplainEachImage() {
        let multi = all.filter(\.isMultiImage)
        XCTAssertEqual(Set(multi.map(\.id)), ["suitcase", "concert"])
        for preset in multi {
            XCTAssertNotNil(preset.input.roleHint, "\(preset.id)：多图玩法要说清每张是什么")
        }
    }

    func testMultiImagePresetsLabelEachSlot() {
        // 素材列表上要显示角色（底图 / 素材 / 人像 / 氛围参考），不然对不上提示词里的「图一」。
        for preset in all where preset.isMultiImage {
            XCTAssertFalse(preset.input.roleTitles.isEmpty, preset.id)
        }
        let suitcase = all.first { $0.id == "suitcase" }!
        XCTAssertEqual(suitcase.input.roleTitle(at: 0), "底图")
        XCTAssertEqual(suitcase.input.roleTitle(at: 1), "素材")
        XCTAssertEqual(suitcase.input.roleTitle(at: 11), "素材", "最后一个角色名要一直重复下去")
    }

    func testSingleImagePresetsHaveNoSlotLabels() {
        let single = all.first { $0.id == "clear-crowd" }!
        XCTAssertNil(single.input.roleTitle(at: 0))
    }

    func testMaterialCountClampsToTheMaximum() {
        let suitcase = all.first { $0.id == "suitcase" }!.input
        XCTAssertEqual(suitcase.materialCount(available: 0), 0)
        XCTAssertEqual(suitcase.materialCount(available: 3), 3)
        XCTAssertEqual(suitcase.materialCount(available: 12), 12)
        XCTAssertEqual(suitcase.materialCount(available: 40), 12, "超出的部分不参与")
    }

    func testShortfallAndUnusedCount() {
        let suitcase = all.first { $0.id == "suitcase" }!.input
        XCTAssertEqual(suitcase.shortfall(available: 1), 1, "最少要 2 张")
        XCTAssertEqual(suitcase.shortfall(available: 2), 0)
        XCTAssertEqual(suitcase.unusedCount(available: 2), 0)
        XCTAssertEqual(suitcase.unusedCount(available: 20), 8)

        let concert = all.first { $0.id == "concert" }!.input
        XCTAssertEqual(concert.materialCount(available: 5), 2, "只要 2 张的玩法，多给就用前 2 张")
        XCTAssertEqual(concert.unusedCount(available: 5), 3)
    }

    func testRedesignedPlaybooksUseSideBySideCompare() {
        // 这几个的输出比例和原图不一样，叠起来滑动会错位，只能并排。
        for id in ["postcard", "travel-poster", "suitcase", "concert"] {
            let preset = all.first { $0.id == id }
            XCTAssertEqual(preset?.compare, .sideBySide, id)
        }
    }

    func testPlaceholdersAndSlotsMatchExactly() {
        for preset in all {
            // 声明了槽位却没用在提示词里 —— 用户填了没用。
            let declared = Set(preset.slots.map(\.id))
            let used = Set(preset.unresolvedPlaceholders(in: preset.prompt))
            XCTAssertEqual(declared, used, "\(preset.id)：槽位声明和提示词里的占位符对不上")
        }
    }

    func testDefaultsFillEveryPlaceholder() {
        for preset in all {
            let filled = preset.resolvedPrompt(values: [:])
            XCTAssertTrue(
                preset.unresolvedPlaceholders(in: filled).isEmpty,
                "\(preset.id)：默认值填完还剩占位符 \(preset.unresolvedPlaceholders(in: filled))")
        }
    }

    func testNoSlotsMeansPromptIsVerbatim() {
        for preset in all where preset.slots.isEmpty {
            XCTAssertEqual(preset.resolvedPrompt(values: [:]), preset.prompt, preset.id)
        }
    }

    func testCustomValueIsSubstitutedAndDecidedByTheUser() {
        let poster = all.first { $0.id == "travel-poster" }!
        let text = poster.resolvedPrompt(values: ["city": "重庆", "cityEn": "CHONGQING"])
        XCTAssertTrue(text.contains("「重庆」"))
        XCTAssertTrue(text.contains("「CHONGQING」"))
        XCTAssertFalse(text.contains("广州"))
    }

    func testBlankValueFallsBackToDefault() {
        // 用户把输入框清空，不该得到一句断掉的提示词。
        let poster = all.first { $0.id == "travel-poster" }!
        let text = poster.resolvedPrompt(values: ["city": "   ", "cityEn": ""])
        XCTAssertTrue(text.contains("「广州」"))
        XCTAssertTrue(text.contains("「GUANGZHOU」"))
    }

    func testDefaultSlotValuesAreTheArticleExamples() {
        let wordArt = all.first { $0.id == "word-art" }!
        let values = wordArt.defaultSlotValues
        XCTAssertEqual(values["word1"], "Chair")
        XCTAssertEqual(values["word2"], "Cat")
        XCTAssertEqual(values["color1"], "白色")
        XCTAssertEqual(values["color2"], "棕色")
    }
}
