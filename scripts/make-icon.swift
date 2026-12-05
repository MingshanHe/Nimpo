// 生成 App 图标：朱红底上一个白色“日”。
// 用法：swift scripts/make-icon.swift <输出的 .iconset 目录>          Mac 图标（圆角、留边）
//       swift scripts/make-icon.swift --ios <输出的 png 文件>         iPhone 图标（1024，满版，系统自己切圆角）
import AppKit

let args = Array(CommandLine.arguments.dropFirst())
let iosMode = args.first == "--ios"

func render(_ px: Int, fullBleed: Bool = false) -> Data {
    // iPhone 图标不能带透明通道（App Store 会拒收），所以满版时用不带 alpha 的 RGB
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: fullBleed ? 3 : 4, hasAlpha: !fullBleed, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: fullBleed ? 32 : 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS 图标留边：内容占 80%
    let inset = fullBleed ? 0 : s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = fullBleed ? 0 : rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSColor(srgbRed: 0xC8 / 255.0, green: 0x43 / 255.0, blue: 0x2B / 255.0, alpha: 1).setFill()
    path.fill()
    let font = NSFont(name: "HiraginoSans-W6", size: rect.width * 0.58) ?? NSFont.boldSystemFont(ofSize: rect.width * 0.58)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(srgbRed: 0.965, green: 0.953, blue: 0.925, alpha: 1)]
    let str = NSAttributedString(string: "日", attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + rect.width * 0.01))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

if iosMode {
    let out = URL(fileURLWithPath: args.count > 1 ? args[1] : "AppIcon-1024.png")
    try! render(1024, fullBleed: true).write(to: out)
    print("icon written to \(out.path)")
} else {
    let out = URL(fileURLWithPath: args.first ?? "AppIcon.iconset")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
        try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
    print("icons written to \(out.path)")
}
