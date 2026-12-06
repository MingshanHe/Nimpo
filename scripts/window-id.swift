// 打印某个进程的主窗口编号，给 screencapture -l 用（scripts/screenshots.sh 截 Mac 版用）。
//   swift scripts/window-id.swift <pid>
import CoreGraphics
import Foundation

guard CommandLine.arguments.count > 1, let pid = Int(CommandLine.arguments[1]) else {
    FileHandle.standardError.write("用法：swift scripts/window-id.swift <pid>\n".data(using: .utf8)!)
    exit(2)
}
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
// 最大的那个是主窗口（菜单、提示框更小）
let best = mine.max { a, b in
    func area(_ w: [String: Any]) -> Double {
        let r = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        return (r["Width"] ?? 0) * (r["Height"] ?? 0)
    }
    return area(a) < area(b)
}
guard let id = best?[kCGWindowNumber as String] as? Int else { exit(1) }
print(id)
