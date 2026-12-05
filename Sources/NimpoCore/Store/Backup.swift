import Foundation

/// 导出和导入：一份 JSON，放到 App 之外。登录后这是账号之外额外的一份。
public struct BackupFile: Codable, Sendable {
    public var format = "nimpo-backup"
    public var version = 1
    public var exportedAt: Date
    public var deviceId: String
    public var rows: [StoredRow]
}

public enum Backup {
    public static func export(_ store: RecordStore, now: Date = Date()) throws -> Data {
        let file = BackupFile(exportedAt: now, deviceId: store.deviceId, rows: store.allRows())
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return try e.encode(file)
    }

    public enum ImportMode { case merge, replace }

    public struct ImportResult: Sendable { public var added: Int; public var updated: Int; public var total: Int }

    /// 导入：merge 按同步的规则合并（追加的取并集，其他取较新的），replace 整个换掉。
    public static func importData(_ data: Data, into store: RecordStore, mode: ImportMode) throws -> ImportResult {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let file = try d.decode(BackupFile.self, from: data)
        guard file.format == "nimpo-backup" else { throw StoreError.sqlite("不是本 App 的备份文件") }
        switch mode {
        case .replace:
            try store.replaceAll(with: file.rows, dirty: true)
            return ImportResult(added: file.rows.count, updated: 0, total: file.rows.count)
        case .merge:
            var added = 0, updated = 0
            for r in file.rows {
                let existed = store.row(r.kind, r.id) != nil
                if try store.mergeRemote(r) {
                    if existed { updated += 1 } else { added += 1 }
                }
            }
            // 合并进来的要推到服务器
            try store.markAllDirty()
            return ImportResult(added: added, updated: updated, total: file.rows.count)
        }
    }

    public static var lastExportKey: String { "lastExportAt" }

    /// 超过 7 天没备份、又没登录账号时，首页提醒。
    public static func needsReminder(store: RecordStore, signedIn: Bool, now: Date = Date()) -> Bool {
        guard !signedIn, store.count(.log) > 0 else { return false }
        guard let s = store.meta(lastExportKey), let t = Double(s) else { return true }
        return now.timeIntervalSince1970 - t > 7 * 86400
    }

    public static func markExported(store: RecordStore, now: Date = Date()) {
        store.setMeta(lastExportKey, String(now.timeIntervalSince1970))
    }
}
