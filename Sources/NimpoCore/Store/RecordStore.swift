import Foundation

/// 一条存储行：和服务器上的 records 表一一对应。
public struct StoredRow: Codable, Sendable, Hashable {
    public var kind: RecordKind
    public var id: String
    public var json: String
    public var version: Double
    public var deleted: Bool
    public init(kind: RecordKind, id: String, json: String, version: Double, deleted: Bool = false) {
        self.kind = kind; self.id = id; self.json = json; self.version = version; self.deleted = deleted
    }
}

/// 所有学习记录都存在一张表里：kind + id 唯一，json 是记录本身。
/// dirty = 1 表示还没推到服务器。
public final class RecordStore: @unchecked Sendable {
    public let db: Database
    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys]; return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d
    }()

    public init(db: Database) throws {
        self.db = db
        try db.exec("""
        CREATE TABLE IF NOT EXISTS records (
          kind TEXT NOT NULL, id TEXT NOT NULL, json TEXT NOT NULL,
          version REAL NOT NULL, dirty INTEGER NOT NULL DEFAULT 1, deleted INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY (kind, id));
        CREATE INDEX IF NOT EXISTS records_dirty ON records(dirty);
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """)
    }

    public static func open(at url: URL) throws -> RecordStore {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try RecordStore(db: Database(path: url.path))
    }

    public static func inMemory() -> RecordStore { try! RecordStore(db: Database(path: nil)) }

    // MARK: 本机元数据（不同步）

    public func meta(_ key: String) -> String? {
        (try? db.run("SELECT value FROM meta WHERE key = ?", [.text(key)]))?.first?.first?.string
    }

    public func setMeta(_ key: String, _ value: String?) {
        if let value {
            _ = try? db.run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
        } else {
            _ = try? db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    public lazy var deviceId: String = {
        if let id = meta("deviceId") { return id }
        let id = IDs.new()
        setMeta("deviceId", id)
        return id
    }()

    // MARK: 记录读写

    public func put<R: Record>(_ r: R, dirty: Bool = true) throws {
        let json = String(decoding: try RecordStore.encoder.encode(r), as: UTF8.self)
        try db.run("""
        INSERT INTO records(kind, id, json, version, dirty, deleted) VALUES(?, ?, ?, ?, ?, 0)
        ON CONFLICT(kind, id) DO UPDATE SET json = excluded.json, version = excluded.version, dirty = excluded.dirty, deleted = 0
        """, [.text(R.kind.rawValue), .text(r.id), .text(json), .double(r.version), .int(dirty ? 1 : 0)])
    }

    public func putAll<R: Record>(_ rs: [R], dirty: Bool = true) throws {
        try db.transaction { tx in
            for r in rs {
                let json = String(decoding: try RecordStore.encoder.encode(r), as: UTF8.self)
                try tx.run("""
                INSERT INTO records(kind, id, json, version, dirty, deleted) VALUES(?, ?, ?, ?, ?, 0)
                ON CONFLICT(kind, id) DO UPDATE SET json = excluded.json, version = excluded.version, dirty = excluded.dirty, deleted = 0
                """, [.text(R.kind.rawValue), .text(r.id), .text(json), .double(r.version), .int(dirty ? 1 : 0)])
            }
        }
    }

    public func get<R: Record>(_ type: R.Type, _ id: String) -> R? {
        guard let row = (try? db.run("SELECT json FROM records WHERE kind = ? AND id = ? AND deleted = 0", [.text(R.kind.rawValue), .text(id)]))?.first,
              let s = row.first?.string else { return nil }
        return try? RecordStore.decoder.decode(R.self, from: Data(s.utf8))
    }

    public func all<R: Record>(_ type: R.Type) -> [R] {
        let rows = (try? db.run("SELECT json FROM records WHERE kind = ? AND deleted = 0", [.text(R.kind.rawValue)])) ?? []
        return rows.compactMap { r in r.first?.string.flatMap { try? RecordStore.decoder.decode(R.self, from: Data($0.utf8)) } }
    }

    public func count(_ kind: RecordKind) -> Int {
        (try? db.run("SELECT COUNT(*) FROM records WHERE kind = ? AND deleted = 0", [.text(kind.rawValue)]))?.first?.first?.int ?? 0
    }

    public func delete(_ kind: RecordKind, _ id: String, at now: Date = Date()) throws {
        try db.run("UPDATE records SET deleted = 1, dirty = 1, version = ? WHERE kind = ? AND id = ?",
                   [.double(now.timeIntervalSince1970 * 1000), .text(kind.rawValue), .text(id)])
    }

    // MARK: 同步用

    /// 还没同步上去的记录数。
    public var dirtyCount: Int {
        (try? db.run("SELECT COUNT(*) FROM records WHERE dirty = 1"))?.first?.first?.int ?? 0
    }

    public func dirtyRows(limit: Int = 500) -> [StoredRow] {
        let rows = (try? db.run("SELECT kind, id, json, version, deleted FROM records WHERE dirty = 1 LIMIT ?", [.int(limit)])) ?? []
        return rows.compactMap { r in
            guard let k = r[0].string.flatMap(RecordKind.init(rawValue:)), let id = r[1].string, let json = r[2].string,
                  let v = r[3].double else { return nil }
            return StoredRow(kind: k, id: id, json: json, version: v, deleted: r[4].int == 1)
        }
    }

    public func markClean(_ rows: [StoredRow]) throws {
        try db.transaction { tx in
            for r in rows {
                // 推送期间本机又改过的（版本变了）保持 dirty
                try tx.run("UPDATE records SET dirty = 0 WHERE kind = ? AND id = ? AND version = ?",
                           [.text(r.kind.rawValue), .text(r.id), .double(r.version)])
            }
        }
    }

    public func markAllDirty() throws { try db.run("UPDATE records SET dirty = 1") }

    public func row(_ kind: RecordKind, _ id: String) -> StoredRow? {
        guard let r = (try? db.run("SELECT kind, id, json, version, deleted FROM records WHERE kind = ? AND id = ?", [.text(kind.rawValue), .text(id)]))?.first,
              let json = r[2].string, let v = r[3].double else { return nil }
        return StoredRow(kind: kind, id: id, json: json, version: v, deleted: r[4].int == 1)
    }

    /// 合并一条来自服务器的记录。按记录种类的规则决定要不要覆盖本机。返回是否改了本机。
    @discardableResult
    public func mergeRemote(_ remote: StoredRow) throws -> Bool {
        let local = row(remote.kind, remote.id)
        switch remote.kind.mergeRule {
        case .append:
            if local != nil { return false }
        case .latest:
            if let local, local.version >= remote.version { return false }
        }
        try db.run("""
        INSERT INTO records(kind, id, json, version, dirty, deleted) VALUES(?, ?, ?, ?, 0, ?)
        ON CONFLICT(kind, id) DO UPDATE SET json = excluded.json, version = excluded.version, dirty = 0, deleted = excluded.deleted
        """, [.text(remote.kind.rawValue), .text(remote.id), .text(remote.json), .double(remote.version), .int(remote.deleted ? 1 : 0)])
        return true
    }

    /// 全部记录（导出、快照用）。
    public func allRows() -> [StoredRow] {
        let rows = (try? db.run("SELECT kind, id, json, version, deleted FROM records")) ?? []
        return rows.compactMap { r in
            guard let k = r[0].string.flatMap(RecordKind.init(rawValue:)), let id = r[1].string, let json = r[2].string,
                  let v = r[3].double else { return nil }
            return StoredRow(kind: k, id: id, json: json, version: v, deleted: r[4].int == 1)
        }
    }

    public func replaceAll(with rows: [StoredRow], dirty: Bool) throws {
        try db.transaction { tx in
            try tx.run("DELETE FROM records")
            for r in rows {
                try tx.run("INSERT INTO records(kind, id, json, version, dirty, deleted) VALUES(?, ?, ?, ?, ?, ?)",
                           [.text(r.kind.rawValue), .text(r.id), .text(r.json), .double(r.version), .int(dirty ? 1 : 0), .int(r.deleted ? 1 : 0)])
            }
        }
    }

    public func wipe() throws {
        try db.run("DELETE FROM records")
    }
}
