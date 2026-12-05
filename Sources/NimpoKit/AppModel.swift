import Foundation
import Observation
import NimpoCore
#if canImport(WidgetKit)
import WidgetKit
#endif
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// 整个 App 的状态：课程、本机记录、学习者、登录同步、AI。界面都从这里取数据。
@MainActor @Observable
public final class AppModel {
    public enum Route: String, CaseIterable, Identifiable, Hashable {
        case learn, practice, stats, settings
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .learn: "学习"
            case .practice: "练习"
            case .stats: "记录"
            case .settings: "设置"
            }
        }
        public var icon: String {
            switch self {
            case .learn: "map"
            case .practice: "square.grid.2x2"
            case .stats: "chart.bar"
            case .settings: "gearshape"
            }
        }
    }

    public enum SyncState: Equatable { case idle, syncing, ok(Date), failed(String) }

    @ObservationIgnored public let index: CourseIndex
    @ObservationIgnored public let store: RecordStore
    @ObservationIgnored public let learner: Learner
    @ObservationIgnored public let audio = AudioService()
    public let speech = SpeechService()

    /// 学习数据变了就加一，界面据此刷新。
    public private(set) var version = 0
    public var route: Route = .learn
    public var session: SessionController?
    public var chat: ChatController?
    public var listening: ListeningController?
    public var showLogin = false
    public var toast: String?
    public var tenMinuteMode = false
    public var tenMinuteStartedAt: Date?

    // 登录和同步
    public private(set) var auth: AuthSession?
    public private(set) var syncState: SyncState = .idle
    public private(set) var devices: [DeviceInfo] = []
    public var pendingMergeSession: AuthSession?
    @ObservationIgnored var syncTask: Task<Void, Never>?

    public let loadError: String?

    public init() {
        var err: String?
        let course: Course
        if let url = ContentLocator.courseURL, let c = try? Course.load(from: url) {
            course = c
        } else {
            err = "找不到课程内容（course.json）。请重新安装 App。"
            course = Course(version: 0, kana: [], stages: [])
        }
        index = CourseIndex(course)
        let s: RecordStore
        AppPaths.migrateIfNeeded()
        do {
            s = try RecordStore.open(at: AppPaths.database)
        } catch {
            err = "打不开本机数据库：\(error)。这次的记录只存在内存里。"
            s = RecordStore.inMemory()
        }
        store = s
        learner = Learner(index: index, store: store)
        loadError = err
        audio.slowByDefault = learner.settings.slowAudio
        auth = AppModel.loadSession()
        AppModel.pruneSnapshots()
    }

    public var settings: Settings { learner.settings }

    public func refresh() {
        version += 1
        audio.slowByDefault = learner.settings.slowAudio
        writeWidgetData()
    }

    public func updateSettings(_ change: (inout Settings) -> Void) {
        var s = learner.settings
        change(&s)
        learner.updateSettings(s)
        refresh()
        Task { await Reminders.reschedule(learner: learner) }
        scheduleSync(after: 3)
    }

    public func flash(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.toast == text { self.toast = nil }
        }
    }

    // MARK: - 开始一节

    public func start(_ runner: SessionRunner?, placement: PlacementTest? = nil) {
        guard let runner else { flash("这一节没有可出的题"); return }
        if runner.isFinished && placement == nil {
            flash(runner.kind == .review ? "现在没有到期的复习" : "这一节没有可出的题")
            return
        }
        audio.stop()
        session = SessionController(model: self, runner: runner, placement: placement)
    }

    public func startContinue() {
        let plan = learner.continuePlan()
        switch plan.kind {
        case .placement: startPlacement()
        case .review(let n): start(learner.makeReview(limit: n))
        case .kana: start(learner.makeKanaPractice())
        case .lesson(let id): start(learner.makeLesson(id))
        case .dialogue(let u): start(learner.makeDialogue(u))
        case .practice:
            if learner.dueCards().isEmpty == false { start(learner.makeReview()) } else { start(learner.makeFlash()) }
        }
    }

    /// 小组件、通知点进来：nimpo://continue 直接开始“接下来”那一节。登录回调由系统登录窗口自己处理。
    public func handle(url: URL) {
        guard url.scheme == "nimpo" else { return }
        switch url.host {
        case "continue":
            route = .learn
            if session == nil && chat == nil && listening == nil { startContinue() }
        case "review":
            route = .learn
            if session == nil { start(learner.makeReview(limit: Learner.maxReviewsPerDay)) }
        default:
            break
        }
    }

    public func startPlacement() {
        let p = PlacementTest(learner: learner)
        start(p.runner, placement: p)
    }

    public func skipPlacement() {
        let p = PlacementTest(learner: learner)
        p.finish(zeroBased: true)
        refresh()
        scheduleSync(after: 1)
    }

    public func startTenMinutes() {
        tenMinuteMode = true
        tenMinuteStartedAt = Date()
        startContinue()
    }

    public var tenMinutesLeft: Bool {
        guard tenMinuteMode, let t = tenMinuteStartedAt else { return false }
        return Date().timeIntervalSince(t) < 9 * 60
    }

    public func open(_ node: PathNodeRef) {
        switch learner.status(of: node) {
        case .locked:
            flash("先完成前面的节点，或者做跳级测试")
        case .current:
            if let reason = learner.newLessonBlockReason, case .lesson = node { flash(reason); return }
            switch node {
            case .lesson(_, let l): start(learner.makeLesson(l))
            case .dialogue(let u, _): start(learner.makeDialogue(u))
            }
        case .done:
            switch node {
            case .lesson(_, let l): start(learner.makeLesson(l, relearn: true))
            case .dialogue(let u, _): start(learner.makeDialogue(u))
            }
        }
    }

    /// 一节结束（做完或中途退出）。
    func sessionEnded(_ record: StudySession?) {
        refresh()
        Task { await Reminders.reschedule(learner: learner) }
        scheduleSync(after: 1)
    }

    // MARK: - 登录和同步

    public var supabaseConfig: SupabaseConfig? {
        let info = Bundle.main.infoDictionary
        let urlString = (store.meta("supabaseURL") ?? (info?["NimpoSupabaseURL"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let key = (store.meta("supabaseKey") ?? (info?["NimpoSupabaseAnonKey"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: urlString), !key.isEmpty, !urlString.isEmpty else { return nil }
        let c = SupabaseConfig(url: url, anonKey: key)
        return c.isValid ? c : nil
    }

    public func setSupabase(url: String, key: String) {
        store.setMeta("supabaseURL", url.isEmpty ? nil : url)
        store.setMeta("supabaseKey", key.isEmpty ? nil : key)
        version += 1
    }

    var client: SupabaseClient? { supabaseConfig.map { SupabaseClient(config: $0) } }

    static func loadSession() -> AuthSession? {
        guard let s = Keychain.get("authSession") else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: Data(s.utf8))
    }

    func saveSession(_ s: AuthSession?) {
        auth = s
        if let s, let d = try? JSONEncoder().encode(s) {
            Keychain.set(String(decoding: d, as: UTF8.self), for: "authSession")
        } else {
            Keychain.set(nil, for: "authSession")
        }
    }

    public func sendCode(email: String) async throws {
        guard let client else { throw CloudError.notConfigured }
        try await client.sendEmailCode(email)
    }

    public func verifyCode(email: String, code: String) async throws {
        guard let client else { throw CloudError.notConfigured }
        let s = try await client.verifyEmailCode(email: email, code: code)
        await signedIn(s)
    }

    public func signInWithGoogle() async throws {
        guard let client else { throw CloudError.notConfigured }
        let verifier = PKCE.verifier()
        let url = client.googleAuthorizeURL(redirect: "nimpo://login-callback", codeChallenge: PKCE.challenge(for: verifier))
        let callback = try await WebAuth.start(url: url, scheme: "nimpo")
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            let desc = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "error_description" }?.value
            throw CloudError.server(400, desc ?? "Google 登录没有完成")
        }
        let s = try await client.exchangeCode(code, verifier: verifier)
        await signedIn(s)
    }

    /// 登录成功：这台设备第一次和这个账号同步、本机又有记录时，先问合并还是替换。
    func signedIn(_ s: AuthSession) async {
        saveSession(s)
        showLogin = false
        guard let client else { return }
        let engine = SyncEngine(store: store, client: client)
        let hasLocal = store.count(.log) > 0 || store.count(.session) > 0
        if !engine.hasSynced(userId: s.userId) && hasLocal {
            let remoteCount = (try? await client.countRecords(token: s.accessToken)) ?? 0
            if remoteCount > 0 {
                pendingMergeSession = s
                return
            }
        }
        await syncNow()
    }

    /// 合并（默认）：两边的记录都保留。替换：用账号里的覆盖本机（先存快照）。
    public func resolveMerge(replaceLocal: Bool) async {
        guard let s = pendingMergeSession, let client else { return }
        pendingMergeSession = nil
        snapshot(reason: "before-login")
        if replaceLocal {
            syncState = .syncing
            do {
                _ = try await SyncEngine(store: store, client: client).replaceLocalWithAccount(session: s)
                learner.reload()
                refresh()
            } catch {
                syncState = .failed(error.localizedDescription)
                return
            }
        }
        await syncNow()
    }

    public func scheduleSync(after seconds: Double) {
        guard auth != nil else { return }
        syncTask?.cancel()
        syncTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { return }
            await self.syncNow()
        }
    }

    public func syncNow() async {
        guard var s = auth, let client else { return }
        if syncState == .syncing { return }
        syncState = .syncing
        do {
            if s.needsRefresh {
                s = try await client.refresh(s)
                saveSession(s)
            }
            let engine = SyncEngine(store: store, client: client)
            if !engine.hasSynced(userId: s.userId) { snapshot(reason: "first-sync") }
            let report = try await engine.sync(session: s, deviceName: AppModel.deviceName, platform: AppModel.platform)
            if report.merged > 0 { learner.reload() }
            syncState = .ok(Date())
            devices = (try? await client.devices(token: s.accessToken)) ?? devices
            refresh()
        } catch let e as CloudError where e.isAuthFailure {
            // 令牌过期：再试一次刷新，不行就要重新登录
            if let refreshed = try? await client.refresh(s) {
                saveSession(refreshed)
                syncState = .idle
                await syncNow()
            } else {
                syncState = .failed("登录已过期，请重新登录")
            }
        } catch {
            syncState = .failed(error.localizedDescription)
        }
    }

    public func signOut() async {
        if let s = auth, let client { await client.signOut(s) }
        saveSession(nil)
        devices = []
        syncState = .idle
    }

    public func deleteAccount() async throws {
        guard let s = auth, let client else { throw CloudError.notSignedIn }
        try await client.deleteAccount(token: s.accessToken)
        store.setMeta("syncCursor:\(s.userId)", nil)
        saveSession(nil)
        devices = []
        syncState = .idle
    }

    public var lastSyncAt: Date? {
        store.meta("lastSyncAt").flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    }

    public static var platform: String {
        #if os(iOS)
        "iPhone"
        #else
        "Mac"
        #endif
    }

    public static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }

    // MARK: - 快照和备份

    /// 同步或导入前存一份本机记录，出问题能找回。只保留最近 10 份。
    @discardableResult
    public func snapshot(reason: String) -> URL? {
        guard let data = try? Backup.export(store) else { return nil }
        let dir = AppPaths.snapshots
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("\(f.string(from: Date()))-\(reason).json")
        try? data.write(to: url)
        AppModel.pruneSnapshots()
        return url
    }

    static func pruneSnapshots() {
        let dir = AppPaths.snapshots
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(10) { try? FileManager.default.removeItem(at: f) }
    }

    public func exportBackup() throws -> Data {
        let d = try Backup.export(store)
        Backup.markExported(store: store)
        version += 1
        return d
    }

    public func importBackup(_ data: Data, replace: Bool) throws -> Backup.ImportResult {
        snapshot(reason: "before-import")
        let r = try Backup.importData(data, into: store, mode: replace ? .replace : .merge)
        learner.reload()
        refresh()
        scheduleSync(after: 1)
        return r
    }

    public var needsBackupReminder: Bool { Backup.needsReminder(store: store, signedIn: auth != nil) }

    // MARK: - AI

    /// 钥匙串只读一次，之后用内存里的（界面刷新时会频繁读到）。
    @ObservationIgnored var aiKeyCache: String?? = nil
    public var aiKey: String? {
        get {
            if let c = aiKeyCache { return c }
            let v = Keychain.get("aiKey")
            aiKeyCache = .some(v)
            return v
        }
        set {
            let v = newValue?.isEmpty == true ? nil : newValue
            Keychain.set(v, for: "aiKey")
            aiKeyCache = .some(v)
            version += 1
        }
    }

    public var tutor: AITutor? {
        guard settings.aiEnabled, let key = aiKey, !key.isEmpty else { return nil }
        return AITutor(client: AIClient(config: AIConfig(settings: settings, apiKey: key)))
    }

    public var levelDescription: String {
        let st = learner.currentStage
        return ["刚学完假名", "能应付便利店和车站", "能简单闲聊"][min(st, 2)] + "（阶段 \(st)）"
    }

    /// 已学的词（陪练时告诉 AI 只用这些）。
    public var learnedWords: [String] {
        index.allWords.filter { (learner.cards[$0.id]?.reps ?? 0) > 0 }.map(\.ja)
    }

    // MARK: - 小组件

    func writeWidgetData() {
        let st = learner.streak()
        let obj: [String: Any] = ["streak": st.days, "due": learner.dueCount, "today": learner.todayUnits,
                                  "goal": settings.dailyGoal, "updated": Date().timeIntervalSince1970]
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        try? FileManager.default.createDirectory(at: AppPaths.dataDir, withIntermediateDirectories: true)
        try? d.write(to: AppPaths.widgetFile)
        #if os(iOS) && canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    // MARK: - 免费账号签名到期（iPhone）

    /// 用免费 Apple ID 装的 App 7 天后签名过期，需要重新安装。读描述文件里的到期时间。
    public var signingExpiry: Date? {
        #if os(iOS)
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"), let b = s.range(of: "</plist>") else { return nil }
        let xml = Data(s[a.lowerBound..<b.upperBound].utf8)
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
        #else
        return nil
        #endif
    }
}
