import Foundation

/// 搜索词 → 分类标签的翻译。
///
/// 分类器给的是英文小写标签（Apple 的 1303 个固定类别），你不会去背它们，
/// 所以这里做一层中文映射。映射目标**必须**是词表里真实存在的名字 ——
/// 单测会拿 `VNClassifyImageRequest.supportedIdentifiers()` 逐个核对，
/// 写错一个词（比如 `sunset` 其实叫 `sunset_sunrise`）就会当场红。
public enum SearchQuery {

    /// 一个词可以命中多个标签（「花」既可能是 flower 也可能是 sunflower）。
    public static let aliasTable: [String: [String]] = [
        // 天空 / 天气 / 时间
        "日落": ["sunset_sunrise"], "夕阳": ["sunset_sunrise"], "黄昏": ["sunset_sunrise"],
        "日出": ["sunset_sunrise"], "朝霞": ["sunset_sunrise"], "晚霞": ["sunset_sunrise", "sky"],
        "天空": ["sky", "blue_sky"], "蓝天": ["blue_sky"], "云": ["sky", "blue_sky"], "多云": ["sky"],
        "阴天": ["sky", "storm"], "暴雨": ["storm"], "下雨": ["storm"], "彩虹": ["rainbow"],
        "晴天": ["blue_sky", "sun"], "太阳": ["sun"],
        // 夜晚 / 星月
        "夜景": ["night_sky"], "星空": ["night_sky", "aurora"], "银河": ["night_sky"],
        "月亮": ["moon"], "月": ["moon"], "极光": ["aurora"],
        // 花 / 植物
        "花": ["flower", "flower_arrangement", "sunflower"], "鲜花": ["flower"],
        "向日葵": ["sunflower"], "植物": ["plant", "decorative_plant"], "树": ["tree", "forest"],
        "森林": ["forest", "tree"], "草": ["grass"], "落叶": ["tree"],
        // 山 / 地貌
        "山": ["mountain", "hill"], "雪山": ["mountain", "snow"], "峡谷": ["canyon", "cliff"],
        "悬崖": ["cliff"], "沙漠": ["desert", "sand", "sand_dune"], "沙丘": ["sand_dune", "sand"],
        "岩石": ["rock_climbing", "cliff"],
        // 水 / 冰雪
        "水": ["water", "water_body"], "湖": ["lake"], "河": ["river"], "海": ["ocean", "beach"],
        "海边": ["beach", "ocean"], "海滩": ["beach"], "瀑布": ["waterfall"],
        "雪": ["snow"], "冰": ["ice"],
        // 城市 / 建筑
        "建筑": ["building", "skyscraper", "tower"], "高楼": ["skyscraper", "building"],
        "城市": ["building", "street", "skyscraper"], "街道": ["street", "road"],
        "路": ["road", "street", "dirt_road"], "桥": ["bridge"], "塔": ["tower", "clock_tower"],
        "室内": ["interior_room", "interior_shop"], "房间": ["interior_room"], "店": ["interior_shop"],
        // 人 / 动物
        "人": ["people", "adult", "crowd"], "人物": ["people", "adult"], "人群": ["crowd", "people"],
        "小孩": ["child", "baby"], "宝宝": ["baby"],
        "动物": ["animal"], "猫": ["cat", "adult_cat"], "狗": ["dog"], "鸟": ["bird"],
        "马": ["horse"], "牛": ["cow"], "羊": ["sheep"], "鱼": ["fish"], "蝴蝶": ["butterfly"],
        "昆虫": ["insect"],
        // 食物 / 饮品
        "食物": ["food"], "美食": ["food", "dessert"], "甜点": ["dessert", "frozen_dessert"],
        "咖啡": ["coffee", "coffee_bean"], "茶": ["tea_drink"], "饮料": ["drink"],
        "水果": ["fruit", "citrus_fruit"], "蔬菜": ["vegetable"],
        // 文字 / 文档 / 交通
        "文档": ["document"], "地图": ["map"], "书": ["book"], "截图": ["screenshot"],
        "图表": ["chart"], "指示牌": ["sign", "street_sign"],
        "车": ["car", "vehicle"], "汽车": ["car"], "自行车": ["bicycle"], "摩托": ["motorcycle"],
        "公交": ["bus"], "火车": ["train", "train_station"], "飞机": ["airplane"], "船": ["boat"],
    ]

    /// 把用户输入拆成若干「要匹配的标签」。
    ///
    /// 规则很简单，故意不做分词：整串先查表；查不到就当英文标签用（原样小写）；
    /// 也因为标签里有 `sunset_sunrise` 这种下划线词，用户直接输英文也该能命中。
    public static func labels(for text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }

        if let mapped = aliasTable[trimmed] { return mapped }

        // 「日落 花」这种多个词：逐个翻，能翻的翻，翻不到的当标签名。
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "，" })
        guard words.count > 1 else { return [trimmed] }
        return words.flatMap { word -> [String] in
            let key = String(word)
            return aliasTable[key] ?? [key]
        }
    }

    /// 这个搜索词是不是「中文词」（用于提示：中文词查的是标签，不是文件名）。
    public static func isMapped(_ text: String) -> Bool {
        aliasTable[text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] != nil
    }
}
