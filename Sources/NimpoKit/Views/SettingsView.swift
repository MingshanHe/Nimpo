import SwiftUI
import UniformTypeIdentifiers
import NimpoCore
#if os(macOS)
import AppKit
#endif

/// 设置：账号和同步、学习、提醒、AI、数据、更新、关于。
public struct SettingsView: View {
    let model: AppModel
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let _ = model.version
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.accountsAvailable { AccountSection(model: model) }
                LearningSection(model: model)
                AISection(model: model)
                DataSection(model: model)
                UpdateSection(model: model)
                AboutSection(model: model)
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }
}

/// 设置里的一组。
struct SettingsGroup<Content: View>: View {
    let title: String
    var sub: String? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: title, sub: sub)
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 14)
        }
    }
}

struct FieldRow: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var secure = false
    var body: some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.ink2).frame(width: 96, alignment: .leading)
            Group {
                if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
            }
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
        }
    }
}

// MARK: - 账号和同步

struct AccountSection: View {
    let model: AppModel
    @State var showServer = false
    @State var url = ""
    @State var key = ""
    @State var confirmSignOut = false

    var body: some View {
        SettingsGroup(title: "账号和同步", sub: "登录后，iPhone 和 Mac 上的进度自动同步；不登录也能完整使用") {
            if let a = model.auth {
                HStack {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.indigo)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.email ?? "已登录").font(.system(size: 14, weight: .medium))
                        Text(syncLine).font(.system(size: 12)).foregroundStyle(syncColor)
                    }
                    Spacer()
                    Button {
                        Task { await model.syncNow() }
                    } label: {
                        if model.syncState == .syncing { ProgressView().controlSize(.small) } else { Text("立即同步") }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.syncState == .syncing)
                }
                if !model.devices.isEmpty {
                    Divider()
                    Text("已登录的设备").font(.system(size: 13, weight: .medium))
                    ForEach(model.devices) { d in
                        HStack {
                            Image(systemName: d.platform == "Mac" ? "laptopcomputer" : "iphone").foregroundStyle(Theme.ink2).frame(width: 20)
                            Text(d.name).font(.system(size: 13))
                            if d.device_id == model.store.deviceId {
                                Text("这台").font(.system(size: 11)).foregroundStyle(Theme.ink3)
                            }
                            Spacer()
                            Text(d.lastSyncDate.map { $0.formatted(.relative(presentation: .named)) } ?? "").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        }
                    }
                }
                Divider()
                Button("退出登录") { confirmSignOut = true }
                    .buttonStyle(.plain).foregroundStyle(Theme.vermilion).font(.system(size: 13))
                    .confirmationDialog("退出登录？", isPresented: $confirmSignOut) {
                        Button("退出登录", role: .destructive) { Task { await model.signOut() } }
                    } message: {
                        Text("本机的学习记录会保留，再次登录后接着同步。")
                    }
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("还没登录").font(.system(size: 14, weight: .medium))
                        Text(model.supabaseConfig == nil ? "先在下面填好同步服务器"
                             : model.canSignInWithApple ? "用 Apple、Google 或邮箱验证码登录" : "用 Google 或邮箱验证码登录")
                            .font(.system(size: 12)).foregroundStyle(Theme.ink2)
                    }
                    Spacer()
                    Button("登录") { model.showLogin = true }
                        .buttonStyle(PrimaryButtonStyle())
                        .frame(width: 120)
                        .disabled(model.supabaseConfig == nil)
                }
            }
            // App Store 版等编译时写好了服务器的不显示（普通用户不需要、也不该改）
            if !model.hasBuiltInServer {
                DisclosureGroup(isExpanded: $showServer) {
                    VStack(alignment: .leading, spacing: 8) {
                        FieldRow(label: "Project URL", text: $url, placeholder: "https://xxxx.supabase.co")
                        FieldRow(label: "anon key", text: $key, placeholder: "eyJ…", secure: true)
                        HStack {
                            Text("在 Supabase 项目的 Settings → API 里能找到。anon key 可以公开，不是密码。")
                                .font(.system(size: 11)).foregroundStyle(Theme.ink3)
                            Spacer()
                            Button("保存") {
                                model.setSupabase(url: url.trimmingCharacters(in: .whitespaces), key: key.trimmingCharacters(in: .whitespaces))
                                model.flash(model.supabaseConfig == nil ? "地址或 key 不对" : "已保存")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    HStack {
                        Text("同步服务器").font(.system(size: 13))
                        Text(model.supabaseConfig == nil ? "未设置" : (model.supabaseConfig!.url.host ?? "")).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    }
                }
                .onAppear {
                    url = model.store.meta("supabaseURL") ?? model.supabaseConfig?.url.absoluteString ?? ""
                    key = model.store.meta("supabaseKey") ?? ""
                }
            }
        }
    }

    var syncLine: String {
        switch model.syncState {
        case .syncing: return "正在同步…"
        case .failed(let m): return "同步失败：\(m)"
        case .ok(let d): return "已同步 · \(d.formatted(date: .omitted, time: .shortened))"
        case .idle:
            if let d = model.lastSyncAt { return "上次同步 \(d.formatted(.relative(presentation: .named)))" }
            return "还没同步过"
        }
    }

    var syncColor: Color {
        if case .failed = model.syncState { return Theme.vermilion }
        return Theme.ink2
    }
}

// MARK: - 学习和提醒

struct LearningSection: View {
    let model: AppModel

    func binding<T>(_ kp: WritableKeyPath<NimpoCore.Settings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: kp] }, set: { v in model.updateSettings { $0[keyPath: kp] = v } })
    }

    var body: some View {
        SettingsGroup(title: "学习") {
            Stepper(value: binding(\.dailyGoal), in: 1...12) {
                HStack {
                    Text("每日目标")
                    Spacer()
                    Text("\(model.settings.dailyGoal) 个单元，约 \(model.settings.dailyGoal * 3) 分钟").foregroundStyle(Theme.ink2)
                }
            }
            Stepper(value: binding(\.newSentencesPerDay), in: 3...12) {
                HStack {
                    Text("每天新句子")
                    Spacer()
                    Text("最多 \(model.settings.newSentencesPerDay) 句").foregroundStyle(Theme.ink2)
                }
            }
            Toggle("默认慢速播放", isOn: binding(\.slowAudio))
            Toggle("显示注音", isOn: binding(\.showFurigana))
            Toggle("出开口题（不方便出声时关掉，换成听力题）", isOn: binding(\.speakingEnabled))
        }
        .font(.system(size: 14))

        SettingsGroup(title: "提醒", sub: "只在本机提醒；完成当天目标后当天不再提醒") {
            #if os(macOS)
            Toggle("Mac 也提醒", isOn: binding(\.macReminderEnabled))
            #endif
            Toggle("每天提醒", isOn: binding(\.reminderEnabled))
            Toggle("跟着我常学的时段自动调整", isOn: binding(\.autoReminderHours))
            HStack {
                Text("提醒时间").foregroundStyle(Theme.ink2)
                Spacer()
                let hours = model.settings.autoReminderHours ? model.learner.suggestedReminderHours() : model.settings.reminderHours
                Text(hours.map { String(format: "%02d:00", $0) }.joined(separator: "、"))
            }
            if !model.settings.autoReminderHours {
                HStack {
                    Stepper("早上 \(model.settings.reminderHours.first ?? 8) 点", value: Binding(
                        get: { model.settings.reminderHours.first ?? 8 },
                        set: { v in model.updateSettings { $0.reminderHours = [v, $0.reminderHours.last ?? 20] } }), in: 5...12)
                    Stepper("晚上 \(model.settings.reminderHours.last ?? 20) 点", value: Binding(
                        get: { model.settings.reminderHours.last ?? 20 },
                        set: { v in model.updateSettings { $0.reminderHours = [$0.reminderHours.first ?? 8, v] } }), in: 13...23)
                }
            }
        }
        .font(.system(size: 14))
    }
}

// MARK: - AI

struct AISection: View {
    let model: AppModel
    @State var key = ""
    @State var testing = false
    @State var testResult: String?
    @State var askConsent = false

    func binding<T>(_ kp: WritableKeyPath<NimpoCore.Settings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: kp] }, set: { v in model.updateSettings { $0[keyPath: kp] = v } })
    }

    func textBinding(_ kp: WritableKeyPath<NimpoCore.Settings, String>) -> Binding<String> {
        Binding(get: { model.settings[keyPath: kp] }, set: { v in model.updateSettings { $0[keyPath: kp] = v.trimmingCharacters(in: .whitespaces) } })
    }

    var body: some View {
        SettingsGroup(title: "AI", sub: "默认关闭。错题讲解、情景陪练、每周分析、随手记解析会用到。密钥只存在本机钥匙串，不会同步") {
            // 打开前先说清楚会发什么、发给谁，用户同意了才打开（App Store 审核指南 5.1.2(i)）
            Toggle("打开 AI", isOn: Binding(get: { model.settings.aiEnabled }, set: { on in
                if on { askConsent = true } else { model.updateSettings { $0.aiEnabled = false } }
            }))
            .alert("打开 AI 前请确认", isPresented: $askConsent) {
                Button("同意并打开") { model.updateSettings { $0.aiEnabled = true } }
                Button("取消", role: .cancel) {}
            } message: {
                Text(AISection.consentText)
            }
            if model.settings.aiEnabled {
                Picker("服务", selection: binding(\.aiProvider)) {
                    Text("Claude（Anthropic）").tag("anthropic")
                    Text("OpenAI 兼容接口").tag("openai")
                }
                FieldRow(label: "API 密钥", text: $key, placeholder: model.aiKey == nil ? "粘贴密钥" : "已保存（重新粘贴可替换）", secure: true)
                HStack {
                    Button("保存密钥") {
                        model.aiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        key = ""
                        model.flash("密钥已存到钥匙串")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button {
                        test()
                    } label: {
                        if testing { ProgressView().controlSize(.small) } else { Text("测试连接") }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.tutor == nil || testing)
                    if model.aiKey != nil {
                        Button("删除密钥") { model.aiKey = nil }.buttonStyle(.plain).foregroundStyle(Theme.vermilion).font(.system(size: 13))
                    }
                    Spacer()
                }
                if let testResult { Text(testResult).font(.system(size: 12)).foregroundStyle(Theme.ink2) }
                DisclosureGroup("高级：地址和模型") {
                    VStack(alignment: .leading, spacing: 8) {
                        FieldRow(label: "接口地址", text: textBinding(\.aiBaseURL),
                                 placeholder: model.settings.aiProvider == "openai" ? "https://…/v1" : "留空用官方地址")
                        FieldRow(label: "快速模型", text: textBinding(\.aiModelFast))
                        FieldRow(label: "陪练模型", text: textBinding(\.aiModelChat))
                        FieldRow(label: "分析模型", text: textBinding(\.aiModelDeep))
                        Text("快速模型用于错题讲解和随手记，陪练模型用于情景对话和纠错，分析模型用于每周分析。用 Claude 官方地址时，Sonnet 5.5 和 Opus 5.5 开启了服务端兜底（拒答时自动换模型重试）。")
                            .font(.system(size: 11)).foregroundStyle(Theme.ink3)
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 13))
                Divider()
                Toggle("错题“为什么？”讲解", isOn: binding(\.aiExplain))
                Toggle("情景陪练", isOn: binding(\.aiChat))
                Toggle("每周分析", isOn: binding(\.aiWeekly))
                Toggle("随手记解析", isOn: binding(\.aiNotes))
            }
        }
        .font(.system(size: 14))
    }

    static let consentText = """
        AI 功能会用你自己填的密钥，把下面这些内容直接发给你选的 AI 服务（Anthropic 的 Claude，或你填的 OpenAI 兼容接口）：
        · 错题讲解：题目、你选的答案
        · 情景陪练：你打的字或说的话（转成文字后）、你学过的词
        · 随手记：你贴进来的句子
        · 每周分析：这周的学习统计和常错的地方
        不会发送邮箱、账号或设备信息。内容不经过 Nimpo 的服务器；AI 服务怎么处理这些内容，以它的隐私政策为准。随时可以在这里关掉。
        """

    func test() {
        guard let key = model.aiKey else { return }
        testing = true; testResult = nil
        let client = AIClient(config: AIConfig(settings: model.settings, apiKey: key))
        let schema: [String: Any] = ["type": "object", "properties": ["reply": ["type": "string"]],
                                     "required": ["reply"], "additionalProperties": false]
        Task { @MainActor in
            do {
                let o = try await client.json(system: "用 JSON 回答。", messages: [AIMessage(role: "user", text: "用日语说一句“你好”。")],
                                              schema: schema, tier: .fast)
                testResult = "连接成功（\(model.settings.aiModelFast)）：\(o["reply"] as? String ?? "")"
            } catch {
                testResult = "连接失败：\(error.localizedDescription)"
            }
            testing = false
        }
    }
}

// MARK: - 数据

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct DataSection: View {
    let model: AppModel
    @State var exportDoc: BackupDocument?
    @State var exporting = false
    @State var importing = false
    @State var pendingImport: Data?
    @State var confirmDelete = false
    @State var message: String?

    var body: some View {
        SettingsGroup(title: "数据", sub: model.accountsAvailable ? "学习记录都在本机；登录后再同步到你自己的账号" : "学习记录都在本机；可以导出备份，换设备时导入") {
            HStack(spacing: 10) {
                Button("导出备份") {
                    do {
                        exportDoc = BackupDocument(data: try model.exportBackup())
                        exporting = true
                    } catch { message = "导出失败：\(error.localizedDescription)" }
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("导入备份") { importing = true }.buttonStyle(SecondaryButtonStyle())
                #if os(macOS)
                Button("打开快照文件夹") {
                    try? FileManager.default.createDirectory(at: AppPaths.snapshots, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(AppPaths.snapshots)
                }
                .buttonStyle(.plain).foregroundStyle(Theme.indigo).font(.system(size: 13))
                #endif
                Spacer()
            }
            Text("导入前会自动存一份快照。同步、登录前也会存，最多保留 10 份。")
                .font(.system(size: 12)).foregroundStyle(Theme.ink3)
            if let message { Text(message).font(.system(size: 12)).foregroundStyle(Theme.ink2) }
            if model.auth != nil {
                Divider()
                Button("删除账号和云端数据") { confirmDelete = true }
                    .buttonStyle(.plain).foregroundStyle(Theme.vermilion).font(.system(size: 13))
            }
        }
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "nimpo-backup-\(Date().formatted(.iso8601.year().month().day()))") { r in
            if case .failure(let e) = r { message = "导出失败：\(e.localizedDescription)" } else { message = "已导出" }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            switch r {
            case .success(let url):
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                pendingImport = try? Data(contentsOf: url)
                if pendingImport == nil { message = "读不了这个文件" }
            case .failure(let e):
                message = "导入失败：\(e.localizedDescription)"
            }
        }
        .confirmationDialog("怎么导入？", isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })) {
            Button("合并（推荐）") { doImport(replace: false) }
            Button("用备份替换本机记录", role: .destructive) { doImport(replace: true) }
            Button("取消", role: .cancel) { pendingImport = nil }
        } message: {
            Text("合并会保留两边的记录；替换会先存快照再覆盖。")
        }
        .confirmationDialog("删除账号？", isPresented: $confirmDelete) {
            Button("删除账号和云端数据", role: .destructive) {
                Task {
                    do { try await model.deleteAccount(); message = "账号已删除，本机记录还在" }
                    catch { message = "删除失败：\(error.localizedDescription)" }
                }
            }
        } message: {
            Text("云端的学习记录会永久删除，不能恢复。本机的记录保留。")
        }
    }

    func doImport(replace: Bool) {
        guard let d = pendingImport else { return }
        pendingImport = nil
        do {
            let r = try model.importBackup(d, replace: replace)
            message = "导入完成：新增 \(r.added) 条，更新 \(r.updated) 条，共 \(r.total) 条"
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 关于

struct AboutSection: View {
    let model: AppModel
    @State var showDiagnostics = false

    var body: some View {
        SettingsGroup(title: "关于") {
            row("课程", "\(model.index.units.count) 个单元 · \(model.index.allSentences.count) 句 · \(model.index.course.kana.count) 个假名")
            row("音频", "\(ContentLocator.audioFileCount()) 个文件")
            if let d = model.signingExpiry {
                row("签名到期", d.formatted(date: .abbreviated, time: .shortened))
            }
            // App Store 要求 App 里也能找到隐私政策
            if let site = AboutSection.website {
                HStack(spacing: 16) {
                    Link("隐私政策", destination: site.appendingPathComponent("privacy.html"))
                    Link("帮助与支持", destination: site.appendingPathComponent("support.html"))
                    Spacer()
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.indigo)
            }
            DisclosureGroup("诊断信息", isExpanded: $showDiagnostics) {
                DiagnosticsView(model: model).padding(.top, 6)
            }
            .font(.system(size: 13))
        }
        .font(.system(size: 14))
    }

    func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(Theme.ink2); Spacer(); Text(v).multilineTextAlignment(.trailing) }
    }

    /// 网页地址（Info.plist 的 NimpoWebsite，见 App/project.yml）；swift run 时没有，用默认的
    static var website: URL? {
        let raw = (Bundle.main.infoDictionary?["NimpoWebsite"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        return URL(string: raw.isEmpty ? "https://mingshanhe.github.io/Nimpo/" : raw).flatMap { $0.scheme == "https" ? $0 : nil }
    }
}

struct DiagnosticsView: View {
    let model: AppModel
    var body: some View {
        let lines: [(String, String)] = [
            ("设备 id", model.store.deviceId),
            ("数据位置", AppPaths.dataDir.path),
            ("内容位置", ContentLocator.contentURL?.path ?? "未找到"),
            ("卡片", "\(model.store.count(.card))"),
            ("作答记录", "\(model.store.count(.log))"),
            ("学习记录", "\(model.store.count(.session))"),
            ("随手记", "\(model.store.count(.note))"),
            ("未同步", "\(model.store.dirtyCount)"),
            ("到期", "\(model.learner.dueCount)"),
        ]
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines, id: \.0) { k, v in
                HStack(alignment: .top) {
                    Text(k).foregroundStyle(Theme.ink2).frame(width: 72, alignment: .leading)
                    Text(v).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                }
                .font(.system(size: 12, design: .monospaced))
            }
        }
    }
}
