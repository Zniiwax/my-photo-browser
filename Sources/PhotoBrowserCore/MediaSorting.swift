import Foundation

/// 排序依据。
public enum MediaSortKey: String, CaseIterable, Sendable, Identifiable {
    case fileName
    case captureTime

    public var id: String { rawValue }
}

/// 排序顺序。
public enum MediaSortOrder: String, CaseIterable, Sendable, Identifiable {
    case ascending
    case descending

    public var id: String { rawValue }

    public var isAscending: Bool { self == .ascending }
}

/// 列表排序。
///
/// 要点：**「文件名」的升序保持扫描顺序**。扫描器是递归 + 自然排序，同一个目录的
/// 文件天然相邻，所以照片墙是按文件夹分组的；降序则是这份顺序的镜像（同目录内
/// 文件名倒序，目录之间也倒过来），而不是把整个库打散成全局 Z→A。
/// 这样来回切方向时看到的是同一份列表被翻转，不会突然重新分组。
public enum MediaSorting {

    public static func sorted(
        _ items: [MediaItem],
        by key: MediaSortKey,
        order: MediaSortOrder
    ) -> [MediaItem] {
        switch key {
        case .fileName:
            return order.isAscending ? items : Array(items.reversed())
        case .captureTime:
            let sorted = items.sorted(by: isOrderedBefore)
            return order.isAscending ? sorted : Array(sorted.reversed())
        }
    }

    /// 拍摄时间升序；时间相同时按文件名自然排序，保证顺序稳定。
    static func isOrderedBefore(_ lhs: MediaItem, _ rhs: MediaItem) -> Bool {
        if lhs.sortDate == rhs.sortDate {
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }
        return lhs.sortDate < rhs.sortDate
    }
}
