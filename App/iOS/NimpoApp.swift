import SwiftUI
import UIKit
import NimpoKit

@main
struct NimpoApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AudioService.configureSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .onOpenURL { model.handle(url: $0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // 回到前台：拉一下另一台设备上的进度
                Task { await model.syncNow() }
            case .background:
                // 切到后台：向系统多要一点时间，把刚做的推上去
                BackgroundSync.run(model)
            default:
                break
            }
        }
    }
}

@MainActor
enum BackgroundSync {
    final class Box: @unchecked Sendable { var id: UIBackgroundTaskIdentifier = .invalid }

    static func run(_ model: AppModel) {
        let box = Box()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "nimpo-sync") {
            UIApplication.shared.endBackgroundTask(box.id)
            box.id = .invalid
        }
        Task { @MainActor in
            await model.syncNow()
            if box.id != .invalid {
                UIApplication.shared.endBackgroundTask(box.id)
                box.id = .invalid
            }
        }
    }
}
