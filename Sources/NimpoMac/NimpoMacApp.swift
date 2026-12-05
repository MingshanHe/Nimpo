import SwiftUI
import AppKit
import NimpoKit

@main
struct NimpoMacApp: App {
    @State private var model = AppModel()

    init() {
        // swift run 直接运行时也要有 Dock 图标和菜单
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Nimpo 日语", id: "main") {
            RootView(model: model)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
                .onOpenURL { model.handle(url: $0) }
        }
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { model.route = .settings }.keyboardShortcut(",")
            }
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    model.route = .settings
                    Task { await model.updater.check(manual: true) }
                }
                .disabled(!model.updater.canCheck)
            }
            CommandMenu("学习") {
                Button("学习") { model.route = .learn }.keyboardShortcut("1")
                Button("练习") { model.route = .practice }.keyboardShortcut("2")
                Button("记录") { model.route = .stats }.keyboardShortcut("3")
                Divider()
                Button("继续学习") { if model.session == nil { model.startContinue() } }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("只有 1 分钟：闪练") { if model.session == nil { model.start(model.learner.makeFlash()) } }
                Button("有 10 分钟") { if model.session == nil { model.startTenMinutes() } }
                Divider()
                Button("立即同步") { Task { await model.syncNow() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.auth == nil)
            }
        }
    }
}
