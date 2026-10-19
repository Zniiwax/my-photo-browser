import Foundation

/// 侧栏「主题」里的一个分类桶。
///
/// 它**不是新数据**，就是一组标签（Vision 那 1303 类里的名字）——
/// 标签已经在 `PhotoRecord` 里了，筛选通道（`CatalogFilter.labels`）也现成，
/// 所以这一段几乎零成本。
public struct PhotoTheme: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    /// SF Symbol，侧栏上的图标。
    public let symbol: String
    /// 命中其中**任意一个**标签就算属于这个主题。
    public let labels: [String]

    public init(id: String, title: String, symbol: String, labels: [String]) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.labels = labels
    }
}

/// 随包分发的主题桶。
///
/// 选桶的原则：**粗、互不重叠、标签可靠、每类在一万张的库里都够多。**
/// 标签一律取自 `SearchQuery.aliasTable` 里已被单测对着 Vision 词表逐个核对过的名字 ——
/// 这里不新造没验证过的标签，否则主题会静默地永远为空。
///
/// 故意没收进来的：
/// - **夜景**：词表里只有 `night_sky`（夜空），它不等于「夜里拍的照片」，
///   一张夜景城市片很可能拿不到这个标签 —— 做出来会漏掉最典型的那些。
///   真要做，得按 EXIF 拍摄时间的小时数判，那是「元数据桶」不是「标签桶」。
/// - **天空**：`sky` / `blue_sky` 太松（实测命中近七成户外照片），单列等于「所有外景」；
///   所以只留「日落与天象」这一档稀有的。
/// - **雪 / 云 / 星**：都是风光或星空的子集，单独列只会让侧栏变长。
/// - **交通**：飞机 / 车 / 船常同时命中城市或风光，边际信息少 —— 但旅游照里够多，所以留着。
public enum PhotoThemeLibrary {

    public static let all: [PhotoTheme] = [
        PhotoTheme(
            id: "people",
            title: "人像",
            symbol: "person.2",
            labels: ["people", "adult", "crowd", "child", "baby"]),

        PhotoTheme(
            id: "landscape",
            title: "风光",
            symbol: "mountain.2",
            labels: [
                "mountain", "hill", "lake", "river", "ocean", "beach", "waterfall",
                "desert", "canyon", "cliff", "snow", "forest", "tree", "grass"
            ]),

        // 注意这里**故意不含** `sky` / `blue_sky`：
        // 实测在这台机器的一万张库里，`sky` 对任何户外照片都会响（794 张里有 546 张命中），
        // 那一行会退化成「所有外景」，当筛选用毫无价值。
        // 真正稀有的、值得单列的是日落 / 天象：同一批素材里只有 48 张。
        PhotoTheme(
            id: "sunset",
            title: "日落与天象",
            symbol: "sunset",
            labels: ["sunset_sunrise", "sun", "rainbow", "storm"]),

        PhotoTheme(
            id: "night",
            title: "星空",
            symbol: "moon.stars",
            labels: ["night_sky", "moon", "aurora"]),

        PhotoTheme(
            id: "city",
            title: "城市建筑",
            symbol: "building.2",
            labels: [
                "building", "skyscraper", "tower", "bridge", "street", "road",
                "interior_room", "interior_shop"
            ]),

        PhotoTheme(
            id: "food",
            title: "美食",
            symbol: "fork.knife",
            labels: [
                "food", "dessert", "drink", "coffee", "tea_drink", "fruit", "vegetable"
            ]),

        PhotoTheme(
            id: "animal",
            title: "动物",
            symbol: "pawprint",
            labels: [
                "animal", "cat", "dog", "bird", "horse", "cow", "sheep", "fish",
                "butterfly", "insect"
            ]),

        PhotoTheme(
            id: "plant",
            title: "花与植物",
            symbol: "leaf",
            labels: ["flower", "sunflower", "flower_arrangement", "plant", "decorative_plant"]),

        PhotoTheme(
            id: "transport",
            title: "交通",
            symbol: "car",
            labels: [
                "car", "vehicle", "airplane", "train", "train_station", "boat",
                "bicycle", "motorcycle", "bus"
            ]),

        PhotoTheme(
            id: "sign",
            title: "标牌与文档",
            symbol: "doc.text",
            labels: ["sign", "street_sign", "document", "screenshot", "map", "chart", "book"]),
    ]

    public static func theme(id: String?) -> PhotoTheme? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }
}
