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
    public var updated: Date

    public init(
        path: String,
        rating: Int = 0,
        flag: PhotoFlag = .none,
        labels: [String] = [],
        labelsModelID: String? = nil,
        updated: Date = Date()
    ) {
        self.path = path
        self.rating = rating
        self.flag = flag
        self.labels = labels
        self.labelsModelID = labelsModelID
        self.updated = updated
    }

    /// 这条记录是不是空的（既没打分、也没旗标、也没有标签）。
    /// 空的记录没必要留在库里 —— 用户看过一张什么都没标记的照片，不该污染索引。
    public var isEmpty: Bool {
        rating == 0 && flag == .none && labels.isEmpty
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
