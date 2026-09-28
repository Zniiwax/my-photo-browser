import Foundation

/// 本地索引库：存我们自己产生的那些信息（评分 / 旗标 / AI 标签 / 特征值）。
///
/// 三条边界，写清楚免得越界：
/// - **照片只读**：这个库不移动、不复制、不改动照片，只按路径记账；
/// - **删掉它只丢评分和标签**，照片本身毫发无损；
/// - **照片不在了记录就删**（不保留孤儿行，否则库会随着改名 / 移动越攒越脏）。
public final class MediaCatalog: @unchecked Sendable {

    /// 标签/特征值是哪一版模型算的。换模型时用它挑出需要重算的记录。
    public static let currentModelID = "vision-classify-r2"

    private let database: SQLiteDatabase
    private static let schemaVersion = 1

    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        database = try SQLiteDatabase(url: url)
        try migrate()
    }

    /// App 默认的位置：`~/Library/Application Support/PhotoBrowser/catalog.sqlite`。
    public static func defaultURL(bundleID: String = "local.photobrowser.app") throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        return base.appendingPathComponent("PhotoBrowser/catalog.sqlite")
    }

    public static func openDefault() throws -> MediaCatalog {
        try MediaCatalog(url: defaultURL())
    }

    // MARK: - 表结构

    private func migrate() throws {
        try database.execute("""
        CREATE TABLE IF NOT EXISTS photo (
          path TEXT PRIMARY KEY,
          rating INTEGER NOT NULL DEFAULT 0,
          flag TEXT NOT NULL DEFAULT '',
          labels TEXT NOT NULL DEFAULT '',
          feature BLOB,
          model_id TEXT,
          updated REAL NOT NULL DEFAULT 0
        );
        """)
        try database.execute("CREATE INDEX IF NOT EXISTS photo_rating ON photo(rating);")
        try database.execute("CREATE INDEX IF NOT EXISTS photo_flag ON photo(flag);")
        // 标签是逗号分隔的小集合，用 FTS5 让「按标签找」不用全表扫。
        try database.execute("""
        CREATE VIRTUAL TABLE IF NOT EXISTS photo_label USING fts5(path UNINDEXED, labels);
        """)
        database.userVersion = Self.schemaVersion
    }

    // MARK: - 读

    public func record(for path: String) -> PhotoRecord? {
        var result: PhotoRecord?
        try? database.query(Self.selectSQL + " WHERE path = ?;", [.text(path)]) { row in
            result = Self.record(from: row)
        }
        return result
    }

    /// 批量取一批路径的记录（网格一次要显示几十上百张）。
    public func records(for paths: [String]) -> [String: PhotoRecord] {
        guard !paths.isEmpty else { return [:] }
        var result: [String: PhotoRecord] = [:]
        for start in stride(from: 0, to: paths.count, by: SQLiteDatabase.batchSize) {
            let slice = Array(paths[start..<min(start + SQLiteDatabase.batchSize, paths.count)])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            try? database.query(
                Self.selectSQL + " WHERE path IN (\(placeholders));",
                slice.map { .text($0) }
            ) { row in
                let record = Self.record(from: row)
                result[record.path] = record
            }
        }
        return result
    }

    /// 命中了哪些路径（按标签 / 星级 / 旗标筛）。`limit` 兜底，避免一次拉回十万条。
    public func matchingPaths(_ filter: CatalogFilter, limit: Int = 20000) -> [String] {
        var conditions: [String] = []
        var bindings: [SQLiteDatabase.Value] = []

        if filter.minimumRating > 0 {
            conditions.append("rating >= ?")
            bindings.append(.int(filter.minimumRating))
        }
        if let flag = filter.flag {
            conditions.append("flag = ?")
            bindings.append(.text(flag == .none ? "" : flag.rawValue))
        }
        if !filter.includeRejected {
            conditions.append("flag <> 'reject'")
        }
        for label in filter.labels {
            // 标签列是 "a,b,c"，用固定的逗号边界比，避免 "sun" 命中 "sunflower"。
            conditions.append("(',' || labels || ',') LIKE ?")
            bindings.append(.text("%,\(label),%"))
        }

        let whereClause = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
        var paths: [String] = []
        try? database.query(
            "SELECT path FROM photo\(whereClause) LIMIT \(limit);", bindings
        ) { row in
            if let path = row.text(0) { paths.append(path) }
        }
        return paths
    }

    /// 所有存过标签的路径 + 它们的标签（搜索框做中文词匹配时用）。
    public func labeledPaths() -> [String: [String]] {
        var result: [String: [String]] = [:]
        try? database.query("SELECT path, labels FROM photo WHERE labels <> '';") { row in
            guard let path = row.text(0), let labels = row.text(1) else { return }
            result[path] = Self.decodeLabels(labels)
        }
        return result
    }

    /// 命中这些标签的路径。**任一命中即可**（OR）—— 搜索时「花」会映射出
    /// flower / sunflower 好几个标签，命中哪个都算；要「同时满足」请用 `matchingPaths`。
    public func paths(matchingLabels labels: [String]) -> [String] {
        guard !labels.isEmpty else { return [] }
        var conditions: [String] = []
        var bindings: [SQLiteDatabase.Value] = []
        for label in labels {
            conditions.append("(',' || labels || ',') LIKE ?")
            bindings.append(.text("%,\(label),%"))
        }
        var paths: [String] = []
        try? database.query(
            "SELECT path FROM photo WHERE " + conditions.joined(separator: " OR ") + ";",
            bindings
        ) { row in
            if let path = row.text(0) { paths.append(path) }
        }
        return paths
    }

    public var count: Int {
        var value = 0
        try? database.query("SELECT count(*) FROM photo;") { value = $0.int(0) }
        return value
    }

    /// 已经用**当前模型**分析过、并且真的存下了标签的路径。
    ///
    /// 为什么返回「已分析的」而不是「待分析的」：库里根本没有记录的照片（从没打过
    /// 分也没标过）在 SQL 里是不存在的，用「待分析」的写法会漏掉它们 —— 新照片恰恰
    /// 都是这种。反过来查「已分析」再求差集，新照片、换过模型的照片都会自动进队列。
    public func pathsAnalyzed(modelID: String = currentModelID, limit: Int = 1_000_000) -> Set<String> {
        var paths = Set<String>()
        try? database.query(
            "SELECT path FROM photo WHERE labels <> '' AND model_id = ? LIMIT \(limit);",
            [.text(modelID)]
        ) { row in
            if let path = row.text(0) { paths.insert(path) }
        }
        return paths
    }

    // MARK: - 写

    /// 打分 / 打旗标 / 写标签，统一走这里；空记录会被顺手删掉。
    public func update(_ path: String, _ change: (inout PhotoRecord) -> Void) throws {
        var record = record(for: path) ?? PhotoRecord(path: path)
        change(&record)
        record.updated = Date()
        try write(record)
    }

    /// 一批一起改（打一次分就是一批）。一个事务里写完，几十张也不会卡。
    public func update(paths: [String], _ change: (inout PhotoRecord) -> Void) throws {
        guard !paths.isEmpty else { return }
        try database.transaction {
            for path in paths {
                try update(path, change)
            }
        }
    }

    public func setRating(_ rating: Int, for paths: [String]) throws {
        let clamped = min(max(rating, 0), 5)
        try database.transaction {
            for path in paths {
                try update(path) { $0.rating = clamped }
            }
        }
    }

    public func setFlag(_ flag: PhotoFlag, for paths: [String]) throws {
        try database.transaction {
            for path in paths {
                try update(path) { $0.flag = flag }
            }
        }
    }

    public func setLabels(
        _ labels: [String],
        modelID: String = currentModelID,
        feature: Data? = nil,
        for path: String
    ) throws {
        try update(path) {
            $0.labels = labels
            $0.labelsModelID = modelID
        }
        if let feature {
            try database.run("UPDATE photo SET feature = ? WHERE path = ?;",
                             [.blob(feature), .text(path)])
        }
    }

    /// 照片被删掉 / 移出工作区时，把记录一并清掉。
    public func remove(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        for start in stride(from: 0, to: paths.count, by: SQLiteDatabase.batchSize) {
            let slice = Array(paths[start..<min(start + SQLiteDatabase.batchSize, paths.count)])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let bindings = slice.map { SQLiteDatabase.Value.text($0) }
            try database.run("DELETE FROM photo WHERE path IN (\(placeholders));", bindings)
            try database.run("DELETE FROM photo_label WHERE path IN (\(placeholders));", bindings)
        }
    }

    private func write(_ record: PhotoRecord) throws {
        let labelsText = record.labels.joined(separator: ",")
        if record.isEmpty {
            try database.run("DELETE FROM photo WHERE path = ?;", [.text(record.path)])
            try database.run("DELETE FROM photo_label WHERE path = ?;", [.text(record.path)])
            return
        }
        try database.run("""
        INSERT INTO photo(path, rating, flag, labels, model_id, updated)
        VALUES(?, ?, ?, ?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET
          rating = excluded.rating,
          flag = excluded.flag,
          labels = excluded.labels,
          model_id = excluded.model_id,
          updated = excluded.updated;
        """, [
            .text(record.path),
            .int(record.rating),
            .text(record.flag == .none ? "" : record.flag.rawValue),
            .text(labelsText),
            record.labelsModelID.map { SQLiteDatabase.Value.text($0) } ?? .null,
            .real(record.updated.timeIntervalSince1970)
        ])
        try database.run("DELETE FROM photo_label WHERE path = ?;", [.text(record.path)])
        if !labelsText.isEmpty {
            try database.run("INSERT INTO photo_label(path, labels) VALUES(?, ?);",
                             [.text(record.path), .text(labelsText)])
        }
    }

    // MARK: - 行 → 记录

    private static let selectSQL = """
    SELECT path, rating, flag, labels, model_id, updated FROM photo
    """

    private static func record(from row: SQLiteDatabase.Row) -> PhotoRecord {
        let flag = row.text(2).flatMap(PhotoFlag.init(rawValue:)) ?? .none
        return PhotoRecord(
            path: row.text(0) ?? "",
            rating: row.int(1),
            flag: flag,
            labels: decodeLabels(row.text(3) ?? ""),
            labelsModelID: row.text(4),
            updated: Date(timeIntervalSince1970: row.real(5)))
    }

    private static func decodeLabels(_ text: String) -> [String] {
        text.isEmpty ? [] : text.split(separator: ",").map(String.init)
    }
}
