import CryptoKit
import Foundation

/// 服务器地址和公开的 anon key（anon key 本身不是机密，数据靠行级权限保护）。
public struct SupabaseConfig: Codable, Sendable, Equatable {
    public var url: URL
    public var anonKey: String
    public init(url: URL, anonKey: String) { self.url = url; self.anonKey = anonKey }

    public var isValid: Bool { url.scheme == "https" && !anonKey.isEmpty }
}

public struct AuthSession: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var userId: String
    public var email: String?

    public init(accessToken: String, refreshToken: String, expiresAt: Date, userId: String, email: String?) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt
        self.userId = userId; self.email = email
    }

    public var needsRefresh: Bool { expiresAt.timeIntervalSinceNow < 120 }
}

public enum CloudError: Error, LocalizedError, Equatable {
    case notConfigured
    case notSignedIn
    case server(Int, String)
    case network(String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "还没有设置同步服务器"
        case .notSignedIn: "还没有登录"
        case .server(let code, let msg): "服务器返回 \(code)：\(msg)"
        case .network(let m): "网络不通：\(m)"
        case .badResponse: "服务器返回的内容看不懂"
        }
    }

    /// 令牌失效，需要重新登录。
    public var isAuthFailure: Bool {
        if case .server(let code, _) = self { return code == 401 || code == 403 }
        return false
    }
}

/// 从服务器拉下来的一行。
public struct RemoteRow: Codable, Sendable {
    public var kind: String
    public var id: String
    public var json: String
    public var version: Double
    public var deleted: Bool
    public var seq: Int64

    public var stored: StoredRow? {
        guard let k = RecordKind(rawValue: kind) else { return nil }
        return StoredRow(kind: k, id: id, json: json, version: version, deleted: deleted)
    }
}

public struct DeviceInfo: Codable, Sendable, Identifiable, Equatable {
    public var device_id: String
    public var name: String
    public var platform: String
    public var last_sync: String?
    public var id: String { device_id }

    public var lastSyncDate: Date? {
        guard let s = last_sync else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// 直接调 Supabase 的 REST 接口（GoTrue 登录 + PostgREST 读写），不依赖第三方库。
public final class SupabaseClient: @unchecked Sendable {
    public let config: SupabaseConfig
    let http: URLSession

    public init(config: SupabaseConfig, http: URLSession = .shared) {
        self.config = config
        self.http = http
    }

    // MARK: 登录

    /// 发 6 位验证码到邮箱。第一次用的邮箱会建账号（服务器关了注册时只有已有账号能登录）。
    public func sendEmailCode(_ email: String) async throws {
        _ = try await request("POST", "auth/v1/otp", body: ["email": email, "create_user": true])
    }

    public func verifyEmailCode(email: String, code: String) async throws -> AuthSession {
        let data = try await request("POST", "auth/v1/verify", body: ["type": "email", "email": email, "token": code])
        return try parseSession(data)
    }

    /// Google 登录的网页地址（PKCE）。
    public func googleAuthorizeURL(redirect: String, codeChallenge: String) -> URL {
        var c = URLComponents(url: config.url.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: redirect),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        return c.url!
    }

    public func exchangeCode(_ code: String, verifier: String) async throws -> AuthSession {
        let data = try await request("POST", "auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "pkce")],
                                     body: ["auth_code": code, "code_verifier": verifier])
        return try parseSession(data)
    }

    /// 「通过 Apple 登录」：把系统给的 identity token 换成登录状态。
    /// Supabase 里要打开 Apple 登录，Client IDs 填 App 的 bundle ID（见 docs/SETUP.md）。
    /// nonce 传原文；发给 Apple 的是它的 SHA-256。
    public func signInWithIdToken(provider: String, idToken: String, nonce: String) async throws -> AuthSession {
        let data = try await request("POST", "auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "id_token")],
                                     body: ["provider": provider, "id_token": idToken, "nonce": nonce])
        return try parseSession(data)
    }

    public func refresh(_ s: AuthSession) async throws -> AuthSession {
        let data = try await request("POST", "auth/v1/token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                     body: ["refresh_token": s.refreshToken])
        return try parseSession(data)
    }

    public func signOut(_ s: AuthSession) async {
        _ = try? await request("POST", "auth/v1/logout", token: s.accessToken)
    }

    func parseSession(_ data: Data) throws -> AuthSession {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = o["access_token"] as? String, let refresh = o["refresh_token"] as? String,
              let user = o["user"] as? [String: Any], let uid = user["id"] as? String else { throw CloudError.badResponse }
        let expiresIn = (o["expires_in"] as? Double) ?? 3600
        let expiresAt = (o["expires_at"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(expiresIn)
        return AuthSession(accessToken: access, refreshToken: refresh, expiresAt: expiresAt, userId: uid, email: user["email"] as? String)
    }

    // MARK: 数据

    public func pull(after seq: Int64, limit: Int, token: String) async throws -> [RemoteRow] {
        let data = try await request("GET", "rest/v1/records", query: [
            URLQueryItem(name: "select", value: "kind,id,json,version,deleted,seq"),
            URLQueryItem(name: "seq", value: "gt.\(seq)"),
            URLQueryItem(name: "order", value: "seq.asc"),
            URLQueryItem(name: "limit", value: String(limit)),
        ], token: token)
        return try JSONDecoder().decode([RemoteRow].self, from: data)
    }

    /// 推送本机改动。服务器上的触发器按规则合并：追加类只插不改，其他的版本新的才覆盖。
    public func push(_ rows: [StoredRow], deviceId: String, token: String) async throws {
        guard !rows.isEmpty else { return }
        let body: [[String: Any]] = rows.map {
            ["kind": $0.kind.rawValue, "id": $0.id, "json": $0.json, "version": $0.version, "deleted": $0.deleted, "device_id": deviceId]
        }
        _ = try await request("POST", "rest/v1/records", query: [URLQueryItem(name: "on_conflict", value: "user_id,kind,id")],
                              body: body, token: token, prefer: "resolution=merge-duplicates,return=minimal")
    }

    public func heartbeat(deviceId: String, name: String, platform: String, token: String) async throws {
        let body: [String: Any] = ["device_id": deviceId, "name": name, "platform": platform,
                                   "last_sync": ISO8601DateFormatter().string(from: Date())]
        _ = try await request("POST", "rest/v1/devices", query: [URLQueryItem(name: "on_conflict", value: "user_id,device_id")],
                              body: body, token: token, prefer: "resolution=merge-duplicates,return=minimal")
    }

    public func devices(token: String) async throws -> [DeviceInfo] {
        let data = try await request("GET", "rest/v1/devices", query: [
            URLQueryItem(name: "select", value: "device_id,name,platform,last_sync"),
            URLQueryItem(name: "order", value: "last_sync.desc"),
        ], token: token)
        return try JSONDecoder().decode([DeviceInfo].self, from: data)
    }

    public func countRecords(token: String) async throws -> Int {
        let data = try await request("GET", "rest/v1/records", query: [
            URLQueryItem(name: "select", value: "id"), URLQueryItem(name: "limit", value: "1"),
        ], token: token)
        return ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.count ?? 0
    }

    /// 删除账号和云端数据（服务器上的 delete_my_account 函数）。
    public func deleteAccount(token: String) async throws {
        _ = try await request("POST", "rest/v1/rpc/delete_my_account", body: [String: Any](), token: token)
    }

    // MARK: 请求

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Any? = nil,
                 token: String? = nil, prefer: String? = nil) async throws -> Data {
        var c = URLComponents(url: config.url.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var req = URLRequest(url: c.url!)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token ?? config.anonKey)", forHTTPHeaderField: "Authorization")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await http.data(for: req)
        } catch {
            throw CloudError.network(error.localizedDescription)
        }
        guard let h = resp as? HTTPURLResponse else { throw CloudError.badResponse }
        guard (200..<300).contains(h.statusCode) else {
            let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = (o?["msg"] ?? o?["message"] ?? o?["error_description"] ?? o?["error"]) as? String
            throw CloudError.server(h.statusCode, msg ?? String(decoding: data.prefix(200), as: UTF8.self))
        }
        return data
    }
}

/// PKCE 的 verifier 和 challenge。
public enum PKCE {
    public static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64url(Data(bytes))
    }

    public static func challenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
