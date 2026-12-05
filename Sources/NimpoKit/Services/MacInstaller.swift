#if os(macOS)
import Foundation

/// Mac 下载版自己更新：
/// 1. 下载新版本的 .dmg，挂载，检查里面的 Nimpo.app（是 Nimpo、版本更新、签名完整），复制到临时文件夹
/// 2. 启动一个小脚本，Nimpo 退出后把旧的 Nimpo.app 换成新的，再打开
/// 换不了（比如系统没允许改「应用程序」里的 App）就放回旧的，并打开 .dmg 让用户自己拖。
enum MacInstaller {
    struct Prepared: Sendable {
        let work: URL          // 这次更新的临时文件夹
        let dmg: URL
        let newApp: URL
        let dest: URL          // 正在运行的 Nimpo.app
        let reason: String?    // 不能直接替换的原因
        var canReplaceInPlace: Bool { reason == nil }
    }

    /// 脚本把结果写在这里，下次打开时告诉用户
    static var logURL: URL { FileManager.default.temporaryDirectory.appendingPathComponent("nimpo-update.log") }

    static func prepare(dmgURL: URL, expectedBuild: Int, currentBuild: Int?,
                        dest: URL = Bundle.main.bundleURL, bundleID: String? = Bundle.main.bundleIdentifier,
                        progress: @escaping @MainActor (Double) -> Void) async throws -> Prepared {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("nimpo-update-\(expectedBuild)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let dmg = work.appendingPathComponent("Nimpo.dmg")
        try await download(dmgURL, to: dmg, progress: progress)
        await progress(1)

        let newApp = work.appendingPathComponent("Nimpo.app")
        try await Task.detached { try extract(dmg: dmg, into: newApp, work: work) }.value

        let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        guard let bundleID, info?["CFBundleIdentifier"] as? String == bundleID else {
            throw UpdateFailure("下载的 .dmg 里不是这个 Nimpo")
        }
        let newBuild = (info?["CFBundleVersion"] as? String).flatMap { Int($0) }
        if let currentBuild, let newBuild, newBuild <= currentBuild {
            throw UpdateFailure("下载的版本（第 \(newBuild) 版）不比现在的新")
        }

        let parent = dest.deletingLastPathComponent()
        var reason: String?
        if dest.path.contains("/AppTranslocation/") {
            reason = "Nimpo 不是从「应用程序」文件夹打开的"
        } else if !fm.isWritableFile(atPath: parent.path) || !fm.isWritableFile(atPath: dest.path) {
            reason = "没有权限修改「\(parent.lastPathComponent)」文件夹里的 Nimpo"
        }
        return Prepared(work: work, dmg: dmg, newApp: newApp, dest: dest, reason: reason)
    }

    static func download(_ url: URL, to dest: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        if url.isFileURL {   // 本机测试
            try FileManager.default.copyItem(at: url, to: dest)
            return
        }
        final class Box: @unchecked Sendable { var observation: NSKeyValueObservation? }
        let box = Box()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
            let task = URLSession.shared.downloadTask(with: req) { tmp, resp, err in
                box.observation?.invalidate()
                if let err { cont.resume(throwing: err); return }
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    cont.resume(throwing: UpdateFailure("下载失败（服务器返回 \(http.statusCode)）")); return
                }
                guard let tmp else { cont.resume(throwing: UpdateFailure("下载失败")); return }
                do { try FileManager.default.moveItem(at: tmp, to: dest); cont.resume() } catch { cont.resume(throwing: error) }
            }
            box.observation = task.progress.observe(\.fractionCompleted) { p, _ in
                let f = p.fractionCompleted
                Task { @MainActor in progress(f) }
            }
            task.resume()
        }
    }

    /// 挂载 .dmg，把里面的 .app 复制出来，检查签名，再卸载
    static func extract(dmg: URL, into newApp: URL, work: URL) throws {
        let mount = work.appendingPathComponent("mnt", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        guard let name = try FileManager.default.contentsOfDirectory(atPath: mount.path).first(where: { $0.hasSuffix(".app") }) else {
            throw UpdateFailure(".dmg 里没有找到 Nimpo")
        }
        try run("/usr/bin/ditto", [mount.appendingPathComponent(name).path, newApp.path])
        do {
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        } catch {
            throw UpdateFailure("新版本的签名不完整，可能没下载完整")
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.terminationStatus == 0 else {
            throw UpdateFailure("\(URL(fileURLWithPath: tool).lastPathComponent) 出错：\(text.prefix(200))")
        }
        return text
    }

    /// 启动替换脚本。之后马上退出 Nimpo，脚本等它退出再动手。
    static func launchReplacer(_ p: Prepared) throws {
        let script = p.work.appendingPathComponent("replace.sh")
        try replaceScript.write(to: script, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: logURL)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [script.path, String(getpid()), p.newApp.path, p.dest.path, p.dmg.path, p.work.path, logURL.path]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    /// 上次自动更新的结果（读完就删）：true 换成功了，false 没换成，nil 没有更新过
    static func takeLastResult() -> Bool? {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return nil }
        try? FileManager.default.removeItem(at: logURL)
        if text.contains("RESULT replaced") { return true }
        if text.contains("RESULT failed") { return false }
        return nil
    }

    // 变量都写成 ${X}：macOS 的 bash 3.2 会把紧跟在 $X 后面的中文当成变量名的一部分
    static let replaceScript = #"""
    #!/bin/sh
    # Nimpo 更新：等旧的 Nimpo 退出，换成新版本再打开；换不了就放回旧的，并打开 .dmg 让用户自己拖。
    PID="$1"; NEW="$2"; DEST="$3"; DMG="$4"; WORK="$5"; LOG="$6"
    exec >"${LOG}" 2>&1
    echo "waiting for pid ${PID}"
    i=0
    while kill -0 "${PID}" 2>/dev/null; do
      i=$((i + 1))
      if [ "${i}" -gt 300 ]; then
        echo "RESULT failed: still running"
        open "${DMG}"
        exit 1
      fi
      sleep 0.2
    done
    BACKUP="${WORK}/old.app"
    if mv "${DEST}" "${BACKUP}"; then
      if ditto "${NEW}" "${DEST}"; then
        xattr -dr com.apple.quarantine "${DEST}" 2>/dev/null
        echo "RESULT replaced ${DEST}"
        open "${DEST}"
        rm -rf "${WORK}"
        exit 0
      fi
      echo "copy failed, restoring"
      rm -rf "${DEST}"
      mv "${BACKUP}" "${DEST}"
    fi
    echo "RESULT failed: could not replace ${DEST}"
    open "${DEST}"
    open "${DMG}"
    exit 1
    """#
}
#endif
