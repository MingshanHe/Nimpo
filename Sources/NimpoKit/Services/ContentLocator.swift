import Foundation
import NimpoCore

/// 找到随 App 打包的课程和音频。
/// SwiftPM 的资源包在自己拼的 Mac .app 里放在 Contents/Resources，Xcode 打的 iOS 包里放在 App 根目录。
public enum ContentLocator {
    static let bundleName = "Nimpo_NimpoKit.bundle"

    public static let contentURL: URL? = {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent(bundleName)) }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(bundleName)"))
        for c in candidates {
            if let b = Bundle(url: c), let u = b.resourceURL?.appendingPathComponent("Content"),
               FileManager.default.fileExists(atPath: u.appendingPathComponent("course.json").path) {
                return u
            }
            let flat = c.appendingPathComponent("Content")
            if FileManager.default.fileExists(atPath: flat.appendingPathComponent("course.json").path) { return flat }
        }
        // 开发时 swift run：Bundle.module 指向 .build 目录
        let m = Bundle.module.resourceURL?.appendingPathComponent("Content")
        if let m, FileManager.default.fileExists(atPath: m.appendingPathComponent("course.json").path) { return m }
        return nil
    }()

    public static var courseURL: URL? { contentURL?.appendingPathComponent("course.json") }

    static let audioDir: URL? = contentURL?.appendingPathComponent("audio")

    /// 课程音频：先找 mp3，再找系统语音生成的 m4a。
    public static func audioURL(_ name: String) -> URL? {
        guard let dir = audioDir else { return nil }
        for ext in ["mp3", "m4a"] {
            let u = dir.appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    public static func audioFileCount() -> Int {
        guard let dir = audioDir else { return 0 }
        return (try? FileManager.default.contentsOfDirectory(atPath: dir.path).count) ?? 0
    }
}

/// 学习记录放在哪里。iPhone 上优先放 App Group 容器，小组件也能读。
public enum AppPaths {
    /// App Group 的 id 写在 Info.plist 的 NimpoAppGroup 里（跟着 bundle id 变）。
    public static var appGroup: String {
        (Bundle.main.object(forInfoDictionaryKey: "NimpoAppGroup") as? String) ?? "group.com.nimpo.japanese"
    }

    static var legacyDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Nimpo", isDirectory: true)
    }

    public static var dataDir: URL {
        // 测试时可以指定别的目录，不碰真实记录
        if let d = ProcessInfo.processInfo.environment["NIMPO_DATA_DIR"], !d.isEmpty {
            return URL(fileURLWithPath: d, isDirectory: true)
        }
        #if os(iOS)
        if let g = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return g.appendingPathComponent("Nimpo", isDirectory: true)
        }
        #endif
        return legacyDir
    }

    public static var database: URL { dataDir.appendingPathComponent("nimpo.sqlite") }
    public static var snapshots: URL { dataDir.appendingPathComponent("snapshots", isDirectory: true) }
    public static var widgetFile: URL { dataDir.appendingPathComponent("widget.json") }

    /// 换了签名方式后 App Group 才可用时，把原来放在 App 自己目录里的记录搬过去，不会像丢了一样。
    public static func migrateIfNeeded() {
        let fm = FileManager.default
        let target = dataDir
        guard target.standardizedFileURL != legacyDir.standardizedFileURL else { return }
        let old = legacyDir.appendingPathComponent("nimpo.sqlite")
        let new = target.appendingPathComponent("nimpo.sqlite")
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: old.path + suffix)
            if fm.fileExists(atPath: from.path) { try? fm.copyItem(at: from, to: URL(fileURLWithPath: new.path + suffix)) }
        }
        let snaps = legacyDir.appendingPathComponent("snapshots")
        if fm.fileExists(atPath: snaps.path) { try? fm.copyItem(at: snaps, to: target.appendingPathComponent("snapshots")) }
    }
}
