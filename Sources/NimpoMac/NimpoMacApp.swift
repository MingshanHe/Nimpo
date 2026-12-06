import SwiftUI
import AppKit
import NimpoKit

@main
struct NimpoMacApp: App {
    @State private var model = NimpoMacApp.shared
    /// 只有一份；截图的演示模式自己开窗口时也用它
    @MainActor static let shared = AppModel()

    init() {
        // swift run 直接运行时也要有 Dock 图标和菜单
        NSApplication.shared.setActivationPolicy(.regular)
        if AppModel.demo { DemoSnapshot.schedule { AnyView(RootView(model: NimpoMacApp.shared)) } }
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
    /// 自己开的窗口（SwiftUI 没开窗口时用）
    static var window: NSWindow?

    /// 启动时就排好（不依赖窗口的 onAppear）：2 秒后把窗口改成 1280×800，8 秒后截图并退出。
    /// 从后台用 open 启动时 SwiftUI 有时不开窗口，这时自己开一个放同样的界面。
    /// 还是没找到窗口时写一个 .txt 说明看到了哪些窗口，照样退出，免得截图脚本一直等。
    nonisolated static func schedule(root: @escaping @MainActor () -> AnyView) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                NSApplication.shared.activate(ignoringOtherApps: true)
                if let w = mainWindow() {
                    w.setContentSize(NSSize(width: 1280, height: 800))
                    w.center()
                } else {
                    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                                     styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                     backing: .buffered, defer: false)
                    w.title = "Nimpo 日语"
                    w.titlebarAppearsTransparent = true
                    w.isReleasedWhenClosed = false
                    w.contentView = NSHostingView(rootView: root())
                    w.center()
                    w.makeKeyAndOrderFront(nil)
                    window = w
                }
            }
        }
        guard let path = AppModel.demoSnapshotPath else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            MainActor.assumeIsolated {
                if let w = mainWindow() {
                    if !save(w, to: path) { return }   // 等脚本用 screencapture 截完再关
                } else {
                    let seen = NSApplication.shared.windows.map { "\($0.className) \($0.frame) visible=\($0.isVisible)" }.joined(separator: "\n")
                    try? "没找到主窗口。所有窗口：\n\(seen)\n".write(toFile: path + ".txt", atomically: true, encoding: .utf8)
                }
                NSApplication.shared.terminate(nil)
            }
        }
    }

    static func mainWindow() -> NSWindow? {
        let ws = NSApplication.shared.windows.filter { $0.frame.width > 400 && $0.contentView != nil }
        return ws.first { $0.isVisible } ?? ws.first
    }

    /// 用系统的窗口截图（截自己的窗口不需要屏幕录制权限）。这个函数在新 SDK 里标成不可用，所以按名字找。
    /// 截不到时写一个 .wid 文件（窗口编号），scripts/screenshots.sh 再用 screencapture -l 截。
    /// 截到了返回 true；返回 false 时窗口要留着，等脚本截完再关。
    static func save(_ window: NSWindow, to path: String) -> Bool {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let id = UInt32(window.windowNumber)
        if let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {   // RTLD_DEFAULT
            let create = unsafeBitCast(sym, to: CreateImage.self)
            // kCGWindowListOptionIncludingWindow = 8；kCGWindowImageBoundsIgnoreFraming = 1 | BestResolution = 8
            if let img = create(.null, 8, id, 1 | 8)?.takeRetainedValue(), img.width > 100 {
                let rep = NSBitmapImageRep(cgImage: img)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                    return true
                }
            }
        }
        try? String(id).write(toFile: path + ".wid", atomically: true, encoding: .utf8)
        return false
    }
}
