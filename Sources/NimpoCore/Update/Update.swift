import Foundation

/// 下载网页上的 version.json：最新一版是第几版、改了什么，以及各种安装方式的下载地址。
/// 由 scripts/make-site.sh 在每次发布时生成；App 的「检查更新」读它。
public struct UpdateFeed: Sendable, Equatable {
    public var build: Int
    public var version: String
    public var published: Date?
    public var notes: String?
    public var page: URL?        // 下载网页
    public var dmg: URL?         // Mac 版 .dmg
    public var manifest: URL?    // iPhone 网页安装版的安装清单（这一版没导出网页安装版时没有）
    public var ipa: URL?         // 给签名工具用的 .ipa

    public init(build: Int, version: String, published: Date? = nil, notes: String? = nil,
                page: URL? = nil, dmg: URL? = nil, manifest: URL? = nil, ipa: URL? = nil) {
        self.build = build; self.version = version; self.published = published; self.notes = notes
        self.page = page; self.dmg = dmg; self.manifest = manifest; self.ipa = ipa
    }

    public enum FeedError: Error, Equatable { case malformed }

    /// 解析 version.json。缺的、格式不对的可选项当作没有；链接只认 https（allowFileURLs 是本机测试用的）。
    public static func decode(_ data: Data, allowFileURLs: Bool = false) throws -> UpdateFeed {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FeedError.malformed }
        let build = (obj["build"] as? Int) ?? (obj["build"] as? String).flatMap { Int($0) } ?? 0
        guard build > 0 else { throw FeedError.malformed }
        func url(_ key: String) -> URL? {
            guard let s = obj[key] as? String, let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.host != nil || u.isFileURL else { return nil }
            if u.scheme == "https" || (allowFileURLs && u.isFileURL) { return u }
            return nil
        }
        let notes = (obj["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return UpdateFeed(build: build,
                          version: (obj["version"] as? String) ?? "",
                          published: (obj["published"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) },
                          notes: notes?.isEmpty == false ? notes : nil,
                          page: url("page"), dmg: url("dmg"), manifest: url("manifest"), ipa: url("ipa"))
    }
}

/// 这份 App 是怎么装的，决定了怎么更新。
public enum InstallChannel: String, Sendable, CaseIterable {
    case dmg          // Mac：下载网页上的 .dmg（不在沙盒里，能自己下载、替换、重新打开）
    case testFlight   // TestFlight（或 App Store）装的：由 TestFlight 更新
    case adhoc        // iPhone：下载网页直接安装的（登记过的设备）：重新点一次安装
    case sideload     // iPhone：签名工具侧载或 Xcode 直接装的：要自己重新签名安装
    case dev          // swift run、模拟器：不检查更新

    public var name: String {
        switch self {
        case .dmg: "Mac 下载版"
        case .testFlight: "TestFlight 版"
        case .adhoc: "网页安装版"
        case .sideload: "侧载版"
        case .dev: "开发版"
        }
    }
}

/// 描述文件（embedded.mobileprovision）里跟更新有关的几项。
/// App Store 和 TestFlight 装的 App 里没有这个文件。
public struct ProvisioningProfile: Sendable, Equatable {
    public var expiration: Date?
    public var getTaskAllow: Bool        // 开发用的描述文件才是 true（免费 Apple ID 侧载、Xcode 直接装）
    public var deviceCount: Int          // 登记的设备数（ad hoc 和开发描述文件有）
    public var allDevices: Bool          // 企业内部分发

    public init(expiration: Date? = nil, getTaskAllow: Bool = false, deviceCount: Int = 0, allDevices: Bool = false) {
        self.expiration = expiration; self.getTaskAllow = getTaskAllow; self.deviceCount = deviceCount; self.allDevices = allDevices
    }

    /// 描述文件是签了名的 CMS 数据，中间夹着一段 XML plist，直接把那段取出来。
    public static func parse(_ data: Data) -> ProvisioningProfile? {
        guard let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"), let b = s.range(of: "</plist>", range: a.upperBound..<s.endIndex) else { return nil }
        guard let xml = s[a.lowerBound..<b.upperBound].data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any] else { return nil }
        let ent = plist["Entitlements"] as? [String: Any]
        return ProvisioningProfile(expiration: plist["ExpirationDate"] as? Date,
                                   getTaskAllow: ent?["get-task-allow"] as? Bool ?? false,
                                   deviceCount: (plist["ProvisionedDevices"] as? [Any])?.count ?? 0,
                                   allDevices: plist["ProvisionsAllDevices"] as? Bool ?? false)
    }

    /// ad hoc（和企业分发）的能从网页重新安装；开发描述文件的是侧载或 Xcode 装的。
    public var channel: InstallChannel {
        if getTaskAllow { return .sideload }
        return deviceCount > 0 || allDevices ? .adhoc : .sideload
    }
}

/// 什么时候检查、什么时候提醒。
public enum UpdatePolicy {
    /// 自动检查的间隔：每次打开 App 查一次，一直开着的话最多 6 小时查一次
    public static let checkInterval: TimeInterval = 6 * 3600
    /// TestFlight 处理新上传的构建要一段时间，发布 1 小时后再提醒，免得点进 TestFlight 还看不到
    public static let testFlightDelay: TimeInterval = 3600
    /// 点「以后再说」后，同一版 3 天内不再弹提醒（设置里照样显示）
    public static let snoozeInterval: TimeInterval = 3 * 86400

    /// 本机编译的 Mac 版用日期时间当构建号（比如 202612061530），不是 GitHub 的编译序号
    public static func isLocalBuild(_ build: Int) -> Bool { build >= 1_000_000 }

    /// 网页上的比这份新。不知道自己是第几版（swift run）就不算。
    public static func isNewer(_ feed: UpdateFeed, than current: Int?) -> Bool {
        guard let current else { return false }
        return feed.build > current
    }

    public static func shouldAutoCheck(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= checkInterval || now < lastCheck
    }

    /// 自动检查发现新版本时，要不要弹提醒。
    public static func shouldPrompt(_ feed: UpdateFeed, current: Int?, channel: InstallChannel,
                                    snoozedBuild: Int?, snoozedAt: Date?, now: Date) -> Bool {
        guard channel != .dev, isNewer(feed, than: current) else { return false }
        if channel == .testFlight, let p = feed.published, now.timeIntervalSince(p) < testFlightDelay { return false }
        if let b = snoozedBuild, b >= feed.build, let at = snoozedAt, now.timeIntervalSince(at) < snoozeInterval { return false }
        return true
    }

    /// iPhone 网页安装版：打开这个链接，系统会问要不要安装，装好后替换现在这个
    public static func installURL(manifest: URL) -> URL? {
        URL(string: "itms-services://?action=download-manifest&url=\(manifest.absoluteString)")
    }

    /// 界面上显示的版本，比如「1.0（第 12 版）」
    public static func label(version: String, build: Int?) -> String {
        let v = version.isEmpty ? "1.0" : version
        guard let build else { return "\(v)（开发版）" }
        return isLocalBuild(build) ? "\(v)（本机编译）" : "\(v)（第 \(build) 版）"
    }
}
