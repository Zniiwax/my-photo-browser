import Foundation
import SQLite3

/// SQLite 的极薄封装。
///
/// 为什么自己写而不用 GRDB：我们只要两三张表、几条查询，为这点事引一个第三方依赖不划算
/// （整个项目目前零依赖，想保住这条）。
///
/// 线程安全：所有访问都串在一把锁里。索引任务在后台跑、UI 在主线程读，两边都会用到它。
final class SQLiteDatabase: @unchecked Sendable {

    enum Value {
        case text(String)
        case int(Int)
        case real(Double)
        case blob(Data)
        case null
    }

    struct Row {
        let statement: OpaquePointer

        func text(_ index: Int32) -> String? {
            guard let pointer = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: pointer)
        }

        func int(_ index: Int32) -> Int { Int(sqlite3_column_int64(statement, index)) }

        func real(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }

        func blob(_ index: Int32) -> Data? {
            guard let pointer = sqlite3_column_blob(statement, index) else { return nil }
            let length = Int(sqlite3_column_bytes(statement, index))
            return length > 0 ? Data(bytes: pointer, count: length) : nil
        }

        func isNull(_ index: Int32) -> Bool {
            sqlite3_column_type(statement, index) == SQLITE_NULL
        }
    }

    enum SQLiteError: LocalizedError {
        case open(String)
        case statement(String, sql: String)
        case step(String, sql: String)

        var errorDescription: String? {
            switch self {
            case .open(let message): return "打不开数据库：\(message)"
            case .statement(let message, let sql): return "SQL 有错（\(message)）：\(sql)"
            case .step(let message, let sql): return "执行失败（\(message)）：\(sql)"
            }
        }
    }

    /// SQLite 的变量上限（`SQLITE_MAX_VARIABLE_NUMBER`）够大，但一次塞几万个参数没意义，
    /// 批量查询按这个粒度切片。
    static let batchSize = 400

    private var handle: OpaquePointer?
    private let lock = NSLock()

    var path: String { String(cString: sqlite3_db_filename(handle, nil)) }

    init(url: URL, readOnly: Bool = false) throws {
        var handle: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE))
            | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "未知错误"
            sqlite3_close(handle)
            throw SQLiteError.open(message)
        }
        self.handle = handle

        // WAL：读写不互相阻塞；NORMAL：每次事务不必 fsync 到盘，够安全也快得多。
        if !readOnly {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA synchronous = NORMAL;")
        }
        try execute("PRAGMA busy_timeout = 1500;")
        try execute("PRAGMA foreign_keys = ON;")
    }

    deinit {
        if let handle { sqlite3_close(handle) }
    }

    // MARK: - 执行

    func execute(_ sql: String) throws {
        try withLock {
            var error: UnsafeMutablePointer<CChar>?
            guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
                let message = error.map { String(cString: $0) } ?? "未知错误"
                sqlite3_free(error)
                throw SQLiteError.step(message, sql: sql)
            }
            sqlite3_free(error)
        }
    }

    func run(_ sql: String, _ bindings: [Value] = []) throws {
        try withLock {
            let statement = try prepare(sql, bindings)
            defer { sqlite3_finalize(statement) }
            let result = sqlite3_step(statement)
            guard result == SQLITE_DONE || result == SQLITE_ROW else {
                throw SQLiteError.step(String(cString: sqlite3_errmsg(handle)), sql: sql)
            }
        }
    }

    func query(_ sql: String, _ bindings: [Value] = [], each: (Row) throws -> Void) throws {
        try withLock {
            let statement = try prepare(sql, bindings)
            defer { sqlite3_finalize(statement) }
            while true {
                let result = sqlite3_step(statement)
                if result == SQLITE_ROW {
                    try each(Row(statement: statement))
                } else if result == SQLITE_DONE {
                    return
                } else {
                    throw SQLiteError.step(String(cString: sqlite3_errmsg(handle)), sql: sql)
                }
            }
        }
    }

    /// 一个事务里跑一批写操作。SQLite 每次 `INSERT` 单独提交会慢两个数量级。
    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
        try execute("COMMIT;")
    }

    var userVersion: Int {
        get { (try? scalar("PRAGMA user_version;")) ?? 0 }
        set { try? execute("PRAGMA user_version = \(newValue);") }
    }

    private func scalar(_ sql: String) throws -> Int {
        var value = 0
        try query(sql) { value = $0.int(0) }
        return value
    }

    // MARK: - 内部

    private func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func prepare(_ sql: String, _ bindings: [Value]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw SQLiteError.statement(String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text):
                sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .int(let number):
                sqlite3_bind_int64(statement, index, Int64(number))
            case .real(let number):
                sqlite3_bind_double(statement, index, number)
            case .blob(let data):
                _ = data.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(buffer.count), Self.transient)
                }
            case .null:
                sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    /// `SQLITE_TRANSIENT`：让 SQLite 自己拷一份，调用方的 buffer 可以立刻释放。
    private static let transient = unsafeBitCast(
        -1, to: sqlite3_destructor_type.self)
}
