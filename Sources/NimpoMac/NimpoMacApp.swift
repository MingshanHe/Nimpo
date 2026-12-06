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
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    // 截图的演示模式：窗口固定成 1280×800，方便拼成 App Store 的截图尺寸
                    if AppModel.demo, let w = NSApplication.shared.windows.first(where: { $0.isVisible }) {
                        w.setContentSize(NSSize(width: 1280, height: 800))
                        w.center()
                        if let path = AppModel.demoSnapshotPath {
                            // 等界面和动画稳定下来再截
                            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                                DemoSnapshot.save(w, to: path)
                                NSApplication.shared.terminate(nil)
                            }
                        }
                    }
                }
                .onOpenURL { model.handle(url: $0) }
        }
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("设置…") { model.route = .settings }.keyboardShortcut(",")
            }
            // App Store 版由 App Store 更新，菜单里不放「检查更新」（App Store 不允许 App 自己更新）
            CommandGroup(after: .appInfo) {
                if model.updater.channel != .store {
                    Button("检查更新…") {
                        model.route = .settings
                        Task { await model.updater.check(manual: true) }
                    }
                    .disabled(!model.updater.canCheck)
                }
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

/// 截图的演示模式：把窗口里的内容按 2 倍分辨率画成 PNG（App 自己画，不需要屏幕录制权限）。
@MainActor
enum DemoSnapshot {
    static func save(_ window: NSWindow, to path: String) {
        guard let view = window.contentView else { return }
        let b = view.bounds
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * scale), pixelsHigh: Int(b.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = b.size
        view.cacheDisplay(in: b, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
