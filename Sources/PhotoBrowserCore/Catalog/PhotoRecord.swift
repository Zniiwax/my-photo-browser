import Foundation

/// 旗标：挑片时最常用的两种判断。
public enum PhotoFlag: String, CaseIterable, Sendable, Identifiable {
    case none
    case pick
    case reject

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "无"
        case .pick: return "保留"
        case .reject: return "淘汰"
        }
    }

    public var symbol: String {
        switch self {
        case .none: return "flag"
        case .pick: return "flag.fill"
        case .reject: return "flag.slash"
        }
    }
}

/// catalog 里一条记录。
///
/// 这些内容**照片文件里没有**，是我们自己产生的：星级、旗标、AI 标签、特征值。
/// 所以它们不进照片文件本身（改用户的照片我们不干），只存在 App 自己的库里。
public struct PhotoRecord: Equatable, Sendable {
    public let path: String
    public var rating: Int
    public var flag: PhotoFlag
    /// AI 给的标签（英文小写，Apple 的分类词表），按置信度从高到低。
    public var labels: [String]
    /// 标签是哪一版模型算的 —— 以后换模型可以按这个挑出来重算。
    public var labelsModelID: String?
    /// 库里有没有这张照片的特征值。
    ///
    /// 只读一个布尔，不把 1.5KB 的向量读进每条记录里 —— 网格一次要读几百条记录，
    /// 真正需要向量的地方（相似搜索）会单独按需取。
    public var hasFeature: Bool
    public var updated: Date

    public init(
        path: String,
        rating: Int = 0,
        flag: PhotoFlag = .none,
        labels: [String] = [],
        labelsModelID: String? = nil,
        hasFeature: Bool = false,
        updated: Date = Date()
    ) {
        self.path = path
        self.rating = rating
        self.flag = flag
        self.labels = labels
        self.labelsModelID = labelsModelID
        self.hasFeature = hasFeature
        self.updated = updated
    }

    /// 这条记录是不是空的（既没打分、也没旗标、也没有标签）。
    /// 空的记录没必要留在库里 —— 用户看过一张什么都没标记的照片，不该污染索引。
    public var isEmpty: Bool {
        rating == 0 && flag == .none && labels.isEmpty
    }

    /// 这一行还有没有任何值得留下的东西。
    ///
    /// 和 `isEmpty` 的区别就是特征值：一张照片可能一个标签都没拿到（纯色图、截图、
    /// 分类器拿不准的极端特写），但特征值算出来了 —— 那也是有价值的存量，
    /// 不能因为"没有标签"就把整行删掉，否则向量会被静默丢弃。
    ///
    /// 还有一类要留：模型跑过、但标签和特征都没拿到（`labelsModelID` 有值）。
    /// 这一行就是「已分析」的标记本身 —— 删掉它，这张照片下次启动又会被排进队列，
    /// 变成每次打开都重跑一遍的死循环。
    public var isBlank: Bool {
        isEmpty && !hasFeature && (labelsModelID?.isEmpty ?? true)
    }
}

/// 筛选条件：星级 / 旗标 / 标签。
public struct CatalogFilter: Equatable, Sendable {
    public var minimumRating: Int
    public var flag: PhotoFlag?
    public var includeRejected: Bool
    /// 必须命中的标签（全部命中）。
    public var labels: [String]

    public init(
        minimumRating: Int = 0,
        flag: PhotoFlag? = nil,
        includeRejected: Bool = true,
        labels: [String] = []
    ) {
        self.minimumRating = minimumRating
        self.flag = flag
        self.includeRejected = includeRejected
        self.labels = labels
    }

    public static let none = CatalogFilter()

    public var isActive: Bool {
        minimumRating > 0 || flag != nil || !includeRejected || !labels.isEmpty
    }
}
