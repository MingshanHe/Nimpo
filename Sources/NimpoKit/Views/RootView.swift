import SwiftUI
import AuthenticationServices
import NimpoCore

/// 应用的根界面。Mac：左边栏 + 内容；iPhone：底部标签栏。
/// 一节课、陪练、听力模式盖在上面全屏显示。
public struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let overlay = model.session != nil || model.chat != nil || model.listening != nil
        ZStack {
            // 盖着一节课时，下面的界面不响应快捷键（比如 ↩ 不会又开一节）
            main
                .disabled(overlay)
                .accessibilityHidden(overlay)
            if let s = model.session {
                SessionView(controller: s, model: model).transition(.opacity).zIndex(2)
            } else if let c = model.chat {
                ChatView(c: c, model: model).transition(.opacity).zIndex(2)
            } else if let l = model.listening {
                ListeningView(c: l, model: model).transition(.opacity).zIndex(2)
            }
            if let t = model.toast {
                VStack {
                    Spacer()
                    Text(t)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Theme.ink.opacity(0.88)))
                        .padding(.bottom, 40)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(3)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.session?.id)
        .animation(.easeOut(duration: 0.18), value: model.chat?.id)
        .animation(.easeOut(duration: 0.18), value: model.listening?.id)
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(isPresented: $model.showLogin) { LoginView(model: model) }
        .confirmationDialog("这台设备上已经有学习记录", isPresented: Binding(
            get: { model.pendingMergeSession != nil }, set: { _ in })) {
            Button("合并（推荐）") { Task { await model.resolveMerge(replaceLocal: false) } }
            Button("用账号里的记录替换本机", role: .destructive) { Task { await model.resolveMerge(replaceLocal: true) } }
        } message: {
            Text("账号里也有记录。合并会保留两边；替换前会先存一份本机快照。")
        }
        // 自动检查发现新版本：不在做题、陪练、听力的时候才弹
        .alert("有新版本", isPresented: Binding(
            get: { model.updater.prompt != nil && !overlay }, set: { if !$0 { model.updater.prompt = nil } }),
               presenting: model.updater.prompt) { feed in
            Button(model.updater.actionTitle(feed)) {
                model.route = .settings
                model.updater.install(feed)
            }
            Button("以后再说", role: .cancel) { model.updater.snooze(feed) }
        } message: { feed in
            Text(UpdatePromptText.message(feed, updater: model.updater))
        }
        .tint(Theme.vermilion)
        .preferredColorScheme(.light)
        .task {
            model.showDemoScreen()
            if let n = model.updater.notice { model.updater.notice = nil; model.flash(n) }
            await Reminders.reschedule(learner: model.learner)
            async let update: Void = model.updater.checkIfDue()
            await model.syncNow()
            await update
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到前台时也查一下（离上次超过 6 小时才真的去查）
            if phase == .active { Task { await model.updater.checkIfDue() } }
        }
    }

    @ViewBuilder var main: some View {
        #if os(macOS)
        MacShell(model: model)
        #else
        PhoneShell(model: model)
        #endif
    }
}

@ViewBuilder func routeView(_ r: AppModel.Route, model: AppModel) -> some View {
    switch r {
    case .learn: LearnView(model: model)
    case .practice: PracticeView(model: model)
    case .stats: StatsView(model: model)
    case .settings: SettingsView(model: model)
    }
}

#if os(macOS)
struct MacShell: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("日").font(.jp(18, .bold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.vermilion))
                    Text("Nimpo 日语").font(.system(size: 15, weight: .semibold))
                }
                .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 14)
                List(selection: Binding(get: { model.route }, set: { if let r = $0 { model.route = r } })) {
                    ForEach(AppModel.Route.allCases) { r in
                        Label(r.title, systemImage: r.icon).tag(r)
                            .badge(r == .settings && model.updater.newer != nil ? Text("新") : nil)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Spacer(minLength: 0)
                if model.accountsAvailable && !AppModel.demo { SyncFooter(model: model) }
            }
            .background(Theme.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            routeView(model.route, model: model)
                .navigationTitle(model.route.title)
        }
        .frame(minWidth: 860, minHeight: 600)
    }
}

struct SyncFooter: View {
    let model: AppModel
    var body: some View {
        Button {
            if model.auth == nil { model.showLogin = model.supabaseConfig != nil; if model.supabaseConfig == nil { model.route = .settings } }
            else { Task { await model.syncNow() } }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink)
                    Text(sub).font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer()
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.auth == nil ? "登录后和 iPhone 同步" : "立即同步")
    }

    var dot: Color {
        switch model.syncState {
        case .failed: Theme.vermilion
        case .syncing: Theme.amber
        default: model.auth == nil ? Theme.ink3 : Theme.green
        }
    }
    var title: String {
        guard let a = model.auth else { return "未登录" }
        return a.email ?? "已登录"
    }
    var sub: String {
        guard model.auth != nil else { return "记录只在这台 Mac 上" }
        switch model.syncState {
        case .syncing: return "正在同步…"
        case .failed: return "同步失败，点一下重试"
        case .ok(let d): return "已同步 \(d.formatted(date: .omitted, time: .shortened))"
        case .idle: return model.lastSyncAt.map { "上次 \($0.formatted(date: .omitted, time: .shortened))" } ?? "还没同步"
        }
    }
}
#else
struct PhoneShell: View {
    @Bindable var model: AppModel
    var body: some View {
        TabView(selection: $model.route) {
            ForEach(AppModel.Route.allCases) { r in
                NavigationStack {
                    routeView(r, model: model)
                        .navigationTitle(r.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
                .tabItem { Label(r.title, systemImage: r.icon) }
                .badge(r == .settings && model.updater.newer != nil ? Text("新") : nil)
                .tag(r)
            }
        }
    }
}
#endif

/// 登录：Apple、Google 或邮箱验证码。
public struct LoginView: View {
    let model: AppModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    @State var appleNonce = ""
    @State var email = ""
    @State var code = ""
    @State var codeSent = false
    @State var busy = false
    @State var error: String?

    public var body: some View {
        VStack(spacing: 16) {
            HStack {
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").foregroundStyle(Theme.ink3) }.buttonStyle(.plain)
            }
            Text("登录后，iPhone 和 Mac 自动同步").font(.system(size: 19, weight: .bold))
            Text("不登录也能完整使用，记录只存在这台设备上。").font(.system(size: 13)).foregroundStyle(Theme.ink2)

            if model.canSignInWithApple {
                SignInWithAppleButton(.signIn) { req in
                    appleNonce = AppleNonce.random()
                    req.requestedScopes = [.email]
                    req.nonce = AppleNonce.sha256(appleNonce)
                } onCompletion: { result in
                    switch result {
                    case .success(let a):
                        guard let cred = a.credential as? ASAuthorizationAppleIDCredential,
                              let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else {
                            error = "没拿到 Apple 的登录凭证，请再试一次"
                            return
                        }
                        let nonce = appleNonce
                        run { try await model.signInWithApple(idToken: token, nonce: nonce) }
                    case .failure(let e):
                        if (e as? ASAuthorizationError)?.code != .canceled { error = "Apple 登录没有完成：\(e.localizedDescription)" }
                    }
                }
                .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                .frame(height: 44)
                .disabled(busy)
            }

            Button {
                run { try await model.signInWithGoogle() }
            } label: {
                HStack {
                    Text("G").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.indigo)
                    Text("用 Google 登录")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(busy)

            HStack { Rectangle().fill(Theme.line).frame(height: 1); Text("或").font(.system(size: 12)).foregroundStyle(Theme.ink3); Rectangle().fill(Theme.line).frame(height: 1) }

            if !codeSent {
                TextField("邮箱", text: $email)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    #endif
                    .onSubmit(sendCode)
                Button("发送 6 位验证码", action: sendCode)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || !email.contains("@"))
            } else {
                Text("验证码已发到 \(email)").font(.system(size: 13)).foregroundStyle(Theme.ink2)
                TextField("6 位验证码", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    #if os(iOS)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    #endif
                    .onSubmit(verify)
                    .onChange(of: code) { _, v in if v.filter(\.isNumber).count == 6 { verify() } }
                HStack {
                    Button("换个邮箱") { codeSent = false; code = "" }.buttonStyle(.plain).foregroundStyle(Theme.ink2)
                    Spacer()
                    Button("登录", action: verify).buttonStyle(PrimaryButtonStyle()).frame(width: 120).disabled(busy || code.count < 6)
                }
            }
            if busy { ProgressView().controlSize(.small) }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.vermilion).multilineTextAlignment(.center) }
            Spacer(minLength: 0)
            Button("先不登录") { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.ink2).font(.system(size: 13))
        }
        .padding(24)
        .frame(minWidth: 360, idealWidth: 380, minHeight: 440)
        .background(Theme.paper)
    }

    func sendCode() {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@") else { return }
        run { try await model.sendCode(email: e); codeSent = true }
    }

    func verify() {
        let c = code.filter(\.isNumber)
        guard c.count == 6, !busy else { return }
        run { try await model.verifyCode(email: email.trimmingCharacters(in: .whitespaces), code: c) }
    }

    func run(_ op: @escaping @MainActor () async throws -> Void) {
        busy = true; error = nil
        Task { @MainActor in
            do { try await op() } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
