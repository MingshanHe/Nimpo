import Foundation
import Observation
import NimpoCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// 检查更新：读下载网页上的 version.json（地址在 Info.plist 的 NimpoUpdateFeed），
/// 有新版本时按这份 App 的安装方式更新：
/// - Mac 下载版：下载 .dmg，退出后替换自己，再重新打开
/// - TestFlight 版：打开 TestFlight
/// - iPhone 网页安装版：打开安装链接，系统弹窗里点「安装」
/// - 侧载版：打开下载网页
@MainActor @Observable
public final class Updater {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case downloading(Double)   // Mac 下载版：0...1
        case installing            // Mac 下载版：已经下载好，马上退出替换
        case failed(String)
    }

    public let channel: InstallChannel
    public let currentVersion: String
    public let currentBuild: Int?
    @ObservationIgnored let feedURL: URL?

    public private(set) var state: State = .idle
    /// 最近一次检查拿到的网页上的最新版本
    public private(set) var latest: UpdateFeed?
    public private(set) var lastCheck: Date?
    /// 自动检查发现、需要弹提醒的新版本
    public var prompt: UpdateFeed?
    /// 打开时要告诉用户的事（Mac 下载版刚自动更新完）
    public var notice: String?
    /// Mac 下载版上次自动替换没成功的原因（再点更新时清掉）
    public private(set) var installProblem: String?
    /// 每台设备自己设，不随账号同步（Mac 和 iPhone 的安装方式不一样）
    public var autoCheck: Bool {
        didSet { store.setMeta(Keys.auto, autoCheck ? "1" : "0") }
    }
    /// 退出、被系统替换之前做的事（把没同步的记录推上去）
    @ObservationIgnored public var beforeRestart: (@MainActor () async -> Void)?
    /// 这几项存在本机数据库的 meta 表里（不同步；也不用 UserDefaults，隐私清单里不用多写理由）
    @ObservationIgnored let store: RecordStore

    enum Keys {
        static let auto = "update.autoCheck"
        static let snoozedBuild = "update.snoozedBuild"
        static let snoozedAt = "update.snoozedAt"
    }

    public init(store: RecordStore, bundle: Bundle = .main) {
        self.store = store
        let info = bundle.infoDictionary ?? [:]
        currentVersion = info["CFBundleShortVersionString"] as? String ?? ""
        currentBuild = (info["CFBundleVersion"] as? String).flatMap { Int($0) }
        // NIMPO_UPDATE_FEED 环境变量是本机测试用的（可以指向 file:// 的 version.json）
        let raw = ProcessInfo.processInfo.environment["NIMPO_UPDATE_FEED"] ?? info["NimpoUpdateFeed"] as? String ?? ""
        let url = URL(string: raw.trimmingCharacters(in: .whitespaces))
        feedURL = (url?.scheme == "https" || url?.isFileURL == true) ? url : nil
        channel = Updater.detectChannel(bundle)
        autoCheck = store.meta(Keys.auto) != "0"
        #if os(macOS)
        if channel == .dmg, let replaced = MacInstaller.takeLastResult() {
            if replaced {
                notice = "已更新到 \(versionLabel)"
            } else {
                installProblem = "上次没能自动换成新版本（可能是系统没允许 Nimpo 修改「应用程序」里的 App）。"
                    + "已经打开了新版本的 .dmg，把 Nimpo 拖进「应用程序」替换就行；"
                    + "也可以在 系统设置 → 隐私与安全性 → App 管理 里允许 Nimpo，再点一次更新。"
            }
        }
        #endif
    }

    /// 开发版（swift run、模拟器）和没写更新地址的不检查
    public var canCheck: Bool { feedURL != nil && channel != .dev }

    public var versionLabel: String { UpdatePolicy.label(version: currentVersion, build: currentBuild) }

    /// 比这份新的版本（检查过才有）
    public var newer: UpdateFeed? {
        guard let latest, UpdatePolicy.isNewer(latest, than: currentBuild) else { return nil }
        return latest
    }

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    // MARK: - 检查

    /// 打开 App、回到前台时调用：打开了自动检查、离上次检查超过 6 小时才查。
    public func checkIfDue() async {
        guard autoCheck, canCheck, !isBusy, UpdatePolicy.shouldAutoCheck(lastCheck: lastCheck, now: Date()) else { return }
        await check(manual: false)
    }

    /// manual：在设置里点的「检查更新」。自动检查失败（比如没网）不显示错误。
    public func check(manual: Bool) async {
        guard let feedURL, channel != .dev, !isBusy else { return }
        state = .checking
        do {
            let feed = try await Updater.fetch(feedURL)
            latest = feed
            lastCheck = Date()
            if UpdatePolicy.isNewer(feed, than: currentBuild) {
                state = .available
                if !manual && UpdatePolicy.shouldPrompt(feed, current: currentBuild, channel: channel,
                                                        snoozedBuild: store.meta(Keys.snoozedBuild).flatMap { Int($0) },
                                                        snoozedAt: store.meta(Keys.snoozedAt).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) },
                                                        now: Date()) {
                    prompt = feed
                }
            } else {
                state = .upToDate
            }
        } catch {
            state = manual ? .failed("检查失败：\(Updater.describe(error))") : .idle
        }
    }

    static func fetch(_ url: URL) async throws -> UpdateFeed {
        if url.isFileURL {
            return try UpdateFeed.decode(try Data(contentsOf: url), allowFileURLs: true)
        }
        // GitHub Pages 前面有 10 分钟的缓存，加个参数拿最新的
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        var req = URLRequest(url: c?.url ?? url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateFailure("服务器返回 \(http.statusCode)")
        }
        do { return try UpdateFeed.decode(data) } catch { throw UpdateFailure("版本信息格式不对") }
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? UpdateFailure { return e.message }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost: return "没有网络"
            case .timedOut: return "连接超时"
            default: break
            }
        }
        return error.localizedDescription
    }

    /// 提醒里点了「以后再说」：这一版 3 天内不再弹
    public func snooze(_ feed: UpdateFeed) {
        store.setMeta(Keys.snoozedBuild, String(feed.build))
        store.setMeta(Keys.snoozedAt, String(Date().timeIntervalSince1970))
        if prompt == feed { prompt = nil }
    }

    // MARK: - 更新

    /// 更新按钮上的字
    public func actionTitle(_ feed: UpdateFeed) -> String {
        switch channel {
        case .dmg: feed.dmg != nil ? "下载并安装" : "打开下载网页"
        case .testFlight: "打开 TestFlight"
        case .adhoc: feed.manifest != nil ? "安装新版本" : "打开下载网页"
        case .sideload, .dev: "打开下载网页"
        }
    }

    /// 这种安装方式怎么更新（设置里的小字）
    public var channelHint: String {
        switch channel {
        case .dmg: "新版本会自动下载，Nimpo 退出后替换成新版本再重新打开。学习记录不受影响。"
        case .testFlight: "TestFlight 版在 TestFlight 里更新。新版本上传后要处理一会儿（一般半小时内）才会出现在 TestFlight 里。"
        case .adhoc: "点「安装新版本」后在系统弹窗里点「安装」，Nimpo 会关掉并换成新版本。学习记录不受影响。"
        case .sideload: "侧载版要用签名工具重新安装新的 .ipa。"
        case .dev: "开发版不检查更新。"
        }
    }

    public func install(_ feed: UpdateFeed) {
        prompt = nil
        installProblem = nil
        switch channel {
        case .dmg:
            #if os(macOS)
            if let dmg = feed.dmg { Task { await installDMG(dmg, feed: feed) } } else { openPage(feed) }
            #else
            openPage(feed)
            #endif
        case .testFlight:
            openTestFlight()
        case .adhoc:
            guard let m = feed.manifest, let url = UpdatePolicy.installURL(manifest: m) else { openPage(feed); return }
            Task {
                // 系统装新版本时会把 Nimpo 关掉，先把记录推上去
                await beforeRestart?()
                open(url)
            }
        case .sideload, .dev:
            openPage(feed)
        }
    }

    func openPage(_ feed: UpdateFeed) {
        if let page = feed.page { open(page) }
    }

    func open(_ url: URL) {
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    static let testFlightStore = URL(string: "https://apps.apple.com/app/testflight/id899247664")!

    func openTestFlight() {
        #if os(iOS)
        UIApplication.shared.open(URL(string: "itms-beta://")!) { ok in
            if !ok { UIApplication.shared.open(Updater.testFlightStore) }
        }
        #else
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TestFlight") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(Updater.testFlightStore)
        }
        #endif
    }

    #if os(macOS)
    func installDMG(_ url: URL, feed: UpdateFeed) async {
        guard !isBusy else { return }
        state = .downloading(0)
        do {
            let prepared = try await MacInstaller.prepare(dmgURL: url, expectedBuild: feed.build, currentBuild: currentBuild) { [weak self] p in
                if case .downloading = self?.state { self?.state = .downloading(p) }
            }
            if !prepared.canReplaceInPlace {
                // 「应用程序」文件夹写不了（不是管理员账号，或者直接在 .dmg 里、下载文件夹里打开的）：打开 .dmg 让用户自己拖
                NSWorkspace.shared.open(prepared.dmg)
                state = .failed("不能自动替换：\(prepared.reason ?? "没有权限")。已经打开新版本的 .dmg，把 Nimpo 拖进「应用程序」替换就行。")
                return
            }
            state = .installing
            await beforeRestart?()
            try MacInstaller.launchReplacer(prepared)
            NSApplication.shared.terminate(nil)
        } catch {
            state = .failed("更新失败：\(Updater.describe(error))")
        }
    }
    #endif

    // MARK: - 安装方式

    static func detectChannel(_ bundle: Bundle) -> InstallChannel {
        #if os(macOS)
        // App Store 沙盒里的是 TestFlight 版；自己打包的 .dmg 版不在沙盒里
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil { return .testFlight }
        return bundle.bundleURL.pathExtension == "app" ? .dmg : .dev
        #else
        #if targetEnvironment(simulator)
        return .dev
        #else
        // App Store 和 TestFlight 装的 App 里没有描述文件
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return .testFlight }
        return ProvisioningProfile.parse(data)?.channel ?? .sideload
        #endif
        #endif
    }
}

struct UpdateFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
