import Foundation

/// 同步：先拉后推。拉下来的按记录种类合并（追加类取并集，其他取版本新的）；推上去的由服务器按同样的规则合并。
public final class SyncEngine: @unchecked Sendable {
    public let store: RecordStore
    public let client: SupabaseClient

    public struct Report: Sendable, Equatable {
        public var pulled = 0
        public var merged = 0
        public var pushed = 0
        public var at = Date()
    }

    public init(store: RecordStore, client: SupabaseClient) {
        self.store = store
        self.client = client
    }

    func cursorKey(_ userId: String) -> String { "syncCursor:\(userId)" }

    public func cursor(for userId: String) -> Int64 { Int64(store.meta(cursorKey(userId)) ?? "0") ?? 0 }

    /// 这台设备是否和这个账号同步过（第一次登录时要问合并还是替换）。
    public func hasSynced(userId: String) -> Bool { store.meta(cursorKey(userId)) != nil }

    public func sync(session: AuthSession, deviceName: String, platform: String) async throws -> Report {
        var report = Report()
        let token = session.accessToken
        // 拉
        var cursor = self.cursor(for: session.userId)
        for _ in 0..<200 {
            let rows = try await client.pull(after: cursor, limit: 500, token: token)
            for r in rows {
                report.pulled += 1
                if let s = r.stored, try store.mergeRemote(s) { report.merged += 1 }
                cursor = max(cursor, r.seq)
            }
            store.setMeta(cursorKey(session.userId), String(cursor))
            if rows.count < 500 { break }
        }
        // 推
        for _ in 0..<200 {
            let dirty = store.dirtyRows(limit: 300)
            if dirty.isEmpty { break }
            try await client.push(dirty, deviceId: store.deviceId, token: token)
            try store.markClean(dirty)
            report.pushed += dirty.count
        }
        try? await client.heartbeat(deviceId: store.deviceId, name: deviceName, platform: platform, token: token)
        store.setMeta("lastSyncAt", String(Date().timeIntervalSince1970))
        return report
    }

    /// 用账号里的记录替换本机（替换前先存一份本机快照）。
    public func replaceLocalWithAccount(session: AuthSession) async throws -> Int {
        var all: [StoredRow] = []
        var cursor: Int64 = 0
        for _ in 0..<400 {
            let rows = try await client.pull(after: cursor, limit: 500, token: session.accessToken)
            all += rows.compactMap(\.stored)
            cursor = rows.map(\.seq).max() ?? cursor
            if rows.count < 500 { break }
        }
        try store.replaceAll(with: all, dirty: false)
        store.setMeta(cursorKey(session.userId), String(cursor))
        return all.count
    }

    public var lastSyncAt: Date? {
        store.meta("lastSyncAt").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    }
}
