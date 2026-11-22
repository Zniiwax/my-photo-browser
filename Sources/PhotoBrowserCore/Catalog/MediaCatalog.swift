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
    /// v2 删掉了没人读的 `photo_label`（FTS5）表 —— 它每次写入都要维护，却从来没被查询过，
    /// 白白让标签存储翻倍、每次写多两条语句。搜索走的是 `photo.labels` 列。
    /// v3 加了 `ai_preset`：用户自己存的 AI 玩法。
    /// v4 加了 `fingerprint`：内容指纹，文件改名 / 移动后靠它把标注认回来。
    private static let schemaVersion = 4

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
        if database.userVersion < 2 {
            try database.execute("DROP TABLE IF EXISTS photo_label;")
        }
        // v3：用户自己存的 AI 玩法。放在这个库里是因为它和评分 / 标签属于同一类东西 ——
        // 我们自己产生的、删了也不影响照片的。所以「删掉这个库只丢评分和标签」这条边界
        // 现在要读成「丢评分、标签和自建玩法」，照片本身仍然毫发无损。
        try database.execute("""
        CREATE TABLE IF NOT EXISTS ai_preset (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          prompt TEXT NOT NULL,
          compare TEXT NOT NULL DEFAULT 'auto',
          note TEXT,
          created REAL NOT NULL DEFAULT 0,
          updated REAL NOT NULL DEFAULT 0
        );
        """)
        // v4：内容指纹。**主键仍然是 path** —— 加一列、扫描时修复，
        // 比"把主键换成指纹"这种一次性大手术安全得多：
        // 前者的失败模式是"和今天一样"，后者是"迁移中途丢数据"。
        //
        // 注意 SQLite 没有 `ADD COLUMN IF NOT EXISTS`，所以要自己查一下列在不在：
        // 否则"库的版本号比实际结构旧"（备份恢复、被降级过）时，这一句会直接报
        // duplicate column name，把整个库打开都卡住。
        if database.userVersion < 4, !tableColumns("photo").contains("fingerprint") {
            try database.execute("ALTER TABLE photo ADD COLUMN fingerprint TEXT;")
        }
        try database.execute(
            "CREATE INDEX IF NOT EXISTS photo_fingerprint ON photo(fingerprint);")
        database.userVersion = Self.schemaVersion
    }

    /// 某张表现有的列名。迁移里用来判断"这一列加过没有"。
    private func tableColumns(_ table: String) -> Set<String> {
        var names = Set<String>()
        try? database.query("PRAGMA table_info(\(table));") { row in
            if let name = row.text(1) { names.insert(name) }
        }
        return names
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

    /// 命中这些标签**任意一个**的照片数（侧栏主题那一排数字）。
    ///
    /// 只 COUNT 不取路径：主题数字要在侧栏上显示 10 行，取回一万条路径再数一遍没必要。
    /// 注意它和 `paths(matchingLabels:)` 一样，是「含」不是「等于」——
    /// 一张照片可以同时属于几个主题，所以各主题的数字加起来会大于总数。
    public func count(matchingLabels labels: [String]) -> Int {
        guard !labels.isEmpty else { return 0 }
        let conditions = labels
            .map { _ in "(',' || labels || ',') LIKE ?" }
            .joined(separator: " OR ")
        let bindings = labels.map { SQLiteDatabase.Value.text("%,\($0),%") }
        var value = 0
        try? database.query("SELECT count(*) FROM photo WHERE \(conditions);", bindings) {
            value = $0.int(0)
        }
        return value
    }

    /// 有多少张照片拿到了标签（= 做过内容分析）。用来判断主题区是不是还没数据。
    public var analyzedCount: Int {
        var value = 0
        try? database.query("SELECT count(*) FROM photo WHERE labels <> '';") {
            value = $0.int(0)
        }
        return value
    }

    public var count: Int {
        var value = 0
        try? database.query("SELECT count(*) FROM photo;") { value = $0.int(0) }
        return value
    }

    /// 已经用**当前模型**跑过的路径 —— 跑过就算，不管有没有拿到标签。
    ///
    /// 判据是 `model_id`，不是 `labels <> ''`。有些照片分类器一个过门槛的标签都给不出
    /// （纯色、截图、极端特写），写进去就是空标签；按"有标签"判「已分析」，它们就会
    /// 永远算没跑过，每次启动都重跑一遍，还每次都说"分析完成 N 张"。
    ///
    /// 为什么返回「已分析的」而不是「待分析的」：库里根本没有记录的照片（从没打过
    /// 分也没标过）在 SQL 里是不存在的，用「待分析」的写法会漏掉它们 —— 新照片恰恰
    /// 都是这种。反过来查「已分析」再求差集，新照片、换过模型的照片都会自动进队列。
    public func pathsAnalyzed(modelID: String = currentModelID, limit: Int = 1_000_000) -> Set<String> {
        var paths = Set<String>()
        try? database.query(
            "SELECT path FROM photo WHERE model_id = ? LIMIT \(limit);",
            [.text(modelID)]
        ) { row in
            if let path = row.text(0) { paths.insert(path) }
        }
        return paths
    }

    /// 跑过当前模型、并且真的存下了可搜索标签的路径。
    ///
    /// 和 `pathsAnalyzed` 的差集就是「分析了但没认出内容」的那一批 —— 界面上要如实报出来，
    /// 而不是把它们算成"可搜索"。
    public func pathsWithLabels(modelID: String = currentModelID, limit: Int = 1_000_000) -> Set<String> {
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

    /// 清掉所有「淘汰」标记，返回清掉了几条。
    ///
    /// 为什么需要它：「连拍去重」认错了的时候（把同一张照片的 RAW 和压缩 RAW
    /// 当成了两张重复），一下就能标掉几百个 —— 逐张去按「清除旗标」太慢了。
    /// 星级和标签都不动，只清旗标。
    public func clearRejectFlags() throws -> Int {
        let paths = try pathsWithFlag(.reject)
        guard !paths.isEmpty else { return 0 }
        try database.transaction {
            for path in paths {
                try update(path) { $0.flag = .none }
            }
        }
        return paths.count
    }

    /// 带某个旗标的所有路径。
    public func pathsWithFlag(_ flag: PhotoFlag) throws -> [String] {
        var result: [String] = []
        try database.query("SELECT path FROM photo WHERE flag = ?;", [.text(flag.rawValue)]) { row in
            if let path = row.text(0) { result.append(path) }
        }
        return result
    }

    public func setLabels(
        _ labels: [String],
        modelID: String = currentModelID,
        feature: Data? = nil,
        for path: String
    ) throws {
        // 顺序有讲究：**先备好行、写好特征值，再写标签**。
        // 反过来的话，一张"没拿到任何标签"的照片会在第一步被判成空记录删掉，
        // 后面那句 UPDATE 就更新了 0 行 —— 特征值被静默丢弃。
        if let feature {
            try database.run("INSERT OR IGNORE INTO photo(path) VALUES(?);", [.text(path)])
            try database.run("UPDATE photo SET feature = ? WHERE path = ?;",
                             [.blob(feature), .text(path)])
        }
        try update(path) {
            $0.labels = labels
            $0.labelsModelID = modelID
        }
    }

    /// 一张照片的特征值（768 维 float16 的原始字节）。没有就是 nil。
    public func feature(for path: String) -> Data? {
        var data: Data?
        try? database.query("SELECT feature FROM photo WHERE path = ?;", [.text(path)]) { row in
            data = row.blob(0)
        }
        return data
    }

    // MARK: - 内容指纹（改名 / 移动后把标注认回来）

    /// 库里全部路径。扫描时用它判断"哪些是没见过的照片"。
    public func allPaths() -> Set<String> {
        var paths = Set<String>()
        try? database.query("SELECT path FROM photo;") { row in
            if let path = row.text(0) { paths.insert(path) }
        }
        return paths
    }

    /// 没有指纹的那些记录（`path` 是它**最后一次见到**的位置）。
    public func pathsMissingFingerprint(limit: Int = 1_000_000) -> [String] {
        var paths: [String] = []
        try? database.query(
            "SELECT path FROM photo WHERE fingerprint IS NULL OR fingerprint = '' LIMIT \(limit);"
        ) { row in
            if let path = row.text(0) { paths.append(path) }
        }
        return paths
    }

    public func storeFingerprint(_ fingerprint: String, for path: String) throws {
        try database.run("UPDATE photo SET fingerprint = ? WHERE path = ?;",
                         [.text(fingerprint), .text(path)])
    }

    /// 把一条记录**搬到新路径**（连同评分、旗标、标签、特征值、指纹一起）。
    ///
    /// 用在一个文件被改名 / 移动之后：新路径库里没有，但它的指纹能对上一条老记录。
    /// 返回是否真的搬了。老路径不存在、或指纹对不上任何一条，都返回 false。
    @discardableResult
    public func adopt(path newPath: String, fingerprint: String) throws -> Bool {
        guard !fingerprint.isEmpty, record(for: newPath) == nil else { return false }
        var oldPath: String?
        try database.query(
            "SELECT path FROM photo WHERE fingerprint = ? AND path <> ? LIMIT 1;",
            [.text(fingerprint), .text(newPath)]
        ) { row in
            oldPath = row.text(0)
        }
        guard let oldPath else { return false }
        try database.run("UPDATE photo SET path = ? WHERE path = ?;", [.text(newPath), .text(oldPath)])
        return true
    }

    /// 清掉**文件确实不在了**的记录（只清给定根目录底下的，不动别的）。
    ///
    /// 为什么带上根目录这个条件：用户把某个文件夹从工作区移走时，
    /// 那里的照片不该丢掉标注 —— 文件还在磁盘上，只是暂时没在工作区里。
    public func pruneMissingPaths(under roots: [String], fileManager: FileManager = .default) -> Int {
        guard !roots.isEmpty else { return 0 }
        let candidates = allPaths().filter { path in
            roots.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
        }
        let missing = candidates.filter { !fileManager.fileExists(atPath: $0) }
        guard !missing.isEmpty else { return 0 }
        try? remove(paths: Array(missing))
        return missing.count
    }

    /// 一批照片的特征值。相似搜索要拿整个库来比，逐张查是几百上千次 SELECT。
    ///
    /// 只返回**有特征值**的那些 —— 没分析过的照片不参与比较，调用方拿到的字典天然就是
    /// "这次比了多少张"，可以直接显示给用户。
    public func features(for paths: [String]) -> [String: [Float]] {
        guard !paths.isEmpty else { return [:] }
        var result: [String: [Float]] = [:]
        for start in stride(from: 0, to: paths.count, by: SQLiteDatabase.batchSize) {
            let slice = Array(paths[start..<min(start + SQLiteDatabase.batchSize, paths.count)])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            try? database.query(
                "SELECT path, feature FROM photo WHERE feature IS NOT NULL AND path IN (\(placeholders));",
                slice.map { .text($0) }
            ) { row in
                guard let path = row.text(0), let blob = row.blob(1) else { return }
                let values = ImageFeature.decode(blob)
                if !values.isEmpty { result[path] = values }
            }
        }
        return result
    }

    /// 照片被删掉 / 移出工作区时，把记录一并清掉。
    public func remove(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        for start in stride(from: 0, to: paths.count, by: SQLiteDatabase.batchSize) {
            let slice = Array(paths[start..<min(start + SQLiteDatabase.batchSize, paths.count)])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let bindings = slice.map { SQLiteDatabase.Value.text($0) }
            try database.run("DELETE FROM photo WHERE path IN (\(placeholders));", bindings)
        }
    }

    private func write(_ record: PhotoRecord) throws {
        let labelsText = record.labels.joined(separator: ",")
        // 判 isBlank 而不是 isEmpty：光有特征值的行也要留着（见 PhotoRecord.isBlank）。
        if record.isBlank {
            try database.run("DELETE FROM photo WHERE path = ?;", [.text(record.path)])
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
    }

    // MARK: - AI 玩法（用户自建）

    /// 用户自己存下来的玩法，按存下来的先后排（先存的在上）。
    ///
    /// 顺序用 `created` 而不是 `updated`：改个名字就让整列重排、下次点错位置，
    /// 比"新的排在最后"更烦人。
    public func aiPresets() -> [AIEditPreset] {
        var presets: [AIEditPreset] = []
        try? database.query(
            "SELECT id, name, prompt, compare, note FROM ai_preset ORDER BY created ASC;"
        ) { row in
            guard let id = row.text(0), let name = row.text(1), let prompt = row.text(2) else { return }
            presets.append(AIEditPreset(
                id: id,
                name: name,
                group: .mine,
                summary: AIEditPreset.summary(fromPrompt: prompt),
                input: .single,
                compare: AIEditPreset.Compare(rawValue: row.text(3) ?? "") ?? .auto,
                prompt: prompt,
                note: row.text(4),
                source: .user))
        }
        return presets
    }

    /// 存一条玩法。同一个 id 再存一次就是改名 / 改提示词，`created` 保持不动。
    @discardableResult
    public func saveAIPreset(
        id: String = AIEditPreset.makeUserID(),
        name: String,
        prompt: String,
        compare: AIEditPreset.Compare = .auto
    ) throws -> AIEditPreset {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw AIEditError.emptyPresetName }
        guard !trimmedPrompt.isEmpty else { throw AIEditError.emptyPrompt }

        let now = Date().timeIntervalSince1970
        let created = aiPresetCreated(id: id) ?? now
        try database.run("""
        INSERT INTO ai_preset(id, name, prompt, compare, note, created, updated)
        VALUES(?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          name = excluded.name,
          prompt = excluded.prompt,
          compare = excluded.compare,
          updated = excluded.updated;
        """, [
            .text(id),
            .text(trimmedName),
            .text(trimmedPrompt),
            .text(compare.rawValue),
            .null,
            .real(created),
            .real(now)
        ])

        return AIEditPreset(
            id: id,
            name: trimmedName,
            group: .mine,
            summary: AIEditPreset.summary(fromPrompt: trimmedPrompt),
            input: .single,
            compare: compare,
            prompt: trimmedPrompt,
            source: .user)
    }

    public func deleteAIPreset(id: String) throws {
        try database.run("DELETE FROM ai_preset WHERE id = ?;", [.text(id)])
    }

    private func aiPresetCreated(id: String) -> Double? {
        var created: Double?
        try? database.query("SELECT created FROM ai_preset WHERE id = ?;", [.text(id)]) {
            created = $0.real(0)
        }
        return created
    }

    // MARK: - 行 → 记录

    private static let selectSQL = """
    SELECT path, rating, flag, labels, model_id, updated, feature IS NOT NULL FROM photo
    """

    private static func record(from row: SQLiteDatabase.Row) -> PhotoRecord {
        let flag = row.text(2).flatMap(PhotoFlag.init(rawValue:)) ?? .none
        return PhotoRecord(
            path: row.text(0) ?? "",
            rating: row.int(1),
            flag: flag,
            labels: decodeLabels(row.text(3) ?? ""),
            labelsModelID: row.text(4),
            hasFeature: row.int(6) != 0,
            updated: Date(timeIntervalSince1970: row.real(5)))
    }

    private static func decodeLabels(_ text: String) -> [String] {
        text.isEmpty ? [] : text.split(separator: ",").map(String.init)
    }
}
