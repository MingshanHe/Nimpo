import Foundation
import SQLite3

public enum StoreError: Error, CustomStringConvertible {
    case sqlite(String)
    public var description: String {
        switch self { case .sqlite(let m): "SQLite: \(m)" }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 很薄的一层 SQLite 封装。所有调用在同一个串行队列上。
public final class Database: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "nimpo.db")

    /// path 为 nil 时用内存数据库（测试用）。
    public init(path: String?) throws {
        let p = path ?? ":memory:"
        guard sqlite3_open_v2(p, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw StoreError.sqlite("无法打开 \(p)")
        }
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
    }

    deinit { sqlite3_close(db) }

    public func exec(_ sql: String) throws {
        try queue.sync {
            var err: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
                let m = err.map { String(cString: $0) } ?? "unknown"
                sqlite3_free(err)
                throw StoreError.sqlite(m)
            }
        }
    }

    public enum Value { case text(String), double(Double), int(Int), null }

    /// 执行一条带参数的语句，返回每行的列值（全按文本或数字取）。
    @discardableResult
    public func run(_ sql: String, _ params: [Value] = []) throws -> [[Value]] {
        try queue.sync { try runUnlocked(sql, params) }
    }

    /// 在一个事务里执行多条语句。
    public func transaction(_ body: (Database.Tx) throws -> Void) throws {
        try queue.sync {
            _ = try runUnlocked("BEGIN IMMEDIATE;", [])
            do {
                try body(Tx(db: self))
                _ = try runUnlocked("COMMIT;", [])
            } catch {
                _ = try? runUnlocked("ROLLBACK;", [])
                throw error
            }
        }
    }

    public struct Tx {
        let db: Database
        @discardableResult
        public func run(_ sql: String, _ params: [Value] = []) throws -> [[Value]] { try db.runUnlocked(sql, params) }
    }

    fileprivate func runUnlocked(_ sql: String, _ params: [Value]) throws -> [[Value]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .text(let s): sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .double(let d): sqlite3_bind_double(stmt, idx, d)
            case .int(let n): sqlite3_bind_int64(stmt, idx, Int64(n))
            case .null: sqlite3_bind_null(stmt, idx)
            }
        }
        var rows: [[Value]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw StoreError.sqlite(String(cString: sqlite3_errmsg(db))) }
            var row: [Value] = []
            for c in 0..<sqlite3_column_count(stmt) {
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: row.append(.int(Int(sqlite3_column_int64(stmt, c))))
                case SQLITE_FLOAT: row.append(.double(sqlite3_column_double(stmt, c)))
                case SQLITE_NULL: row.append(.null)
                default: row.append(.text(String(cString: sqlite3_column_text(stmt, c))))
                }
            }
            rows.append(row)
        }
        return rows
    }
}

extension Database.Value {
    public var string: String? { if case .text(let s) = self { s } else { nil } }
    public var double: Double? {
        switch self {
        case .double(let d): d
        case .int(let n): Double(n)
        default: nil
        }
    }
    public var int: Int? {
        switch self {
        case .int(let n): n
        case .double(let d): Int(d)
        default: nil
        }
    }
}
