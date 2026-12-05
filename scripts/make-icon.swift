// 生成 App 图标：米色纸底上墨色的「Nimpo」，i 上的点是一个朱红圆点（配色同 Sources/NimpoKit/Views/Theme.swift）。
// 用法：
//   swift scripts/make-icon.swift --all                     改了图标后跑这个：重新生成 iPhone、Mac、下载网页的全部图标
//   swift scripts/make-icon.swift <输出的 .iconset 目录>      Mac 图标（圆角、留边、带阴影），scripts/build-mac-app.sh 用
//   swift scripts/make-icon.swift --ios <输出的 png 文件>     iPhone 图标（1024，满版，系统自己切圆角）
import AppKit
import CoreText

let args = Array(CommandLine.arguments.dropFirst())

func color(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}
let paper = color(0xF6F3EC), ink = color(0x1E2227), vermilion = color(0xC8432B)

/// 系统圆体（SF Pro Rounded）的 Heavy
func roundedFont(_ size: CGFloat) -> CTFont {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
    return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
}

/// 在 rect（CoreGraphics 坐标，y 向上）里画纸色底和文字
func drawIcon(_ ctx: CGContext, in rect: CGRect) {
    ctx.setFillColor(paper)
    ctx.fill(rect)

    // 用无点的 ı，点另外画成朱红圆点
    let text = "N\u{0131}mpo"
    func line(_ font: CTFont) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: ink)!, .kern: -0.015 * CTFontGetSize(font)]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }
    let s = rect.width
    ctx.textPosition = .zero
    // 文字宽度占图标的 74%
    let font = roundedFont(100 * s * 0.74 / CTLineGetImageBounds(line(roundedFont(100)), ctx).width)
    let wordmark = line(font)
    let bounds = CTLineGetImageBounds(wordmark, ctx)
    // 横向按字形居中，纵向按小写字母（x 高度）居中，稍微往下一点让 N 和红点不显得头重
    let xHeight = CTFontGetXHeight(font)
    let origin = CGPoint(x: rect.minX + (s - bounds.width) / 2 - bounds.minX, y: rect.minY + s / 2 - xHeight / 2 - s * 0.02)
    ctx.textPosition = origin
    CTLineDraw(wordmark, ctx)

    let x1 = CTLineGetOffsetForStringIndex(wordmark, 1, nil), x2 = CTLineGetOffsetForStringIndex(wordmark, 2, nil)
    let r = CTFontGetSize(font) * 0.1
    let center = CGPoint(x: origin.x + (x1 + x2) / 2, y: origin.y + xHeight + r * 1.55)
    ctx.setFillColor(vermilion)
    ctx.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
}

func render(_ px: Int, fullBleed: Bool = false) -> Data {
    // iPhone 图标不能带透明通道（App Store 会拒收），所以满版时用不带 alpha 的 RGB
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: fullBleed ? 3 : 4, hasAlpha: !fullBleed, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: fullBleed ? 32 : 0)!
    NSGraphicsContext.saveGraphicsState()
    let nsContext = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext
    let s = CGFloat(px)
    if fullBleed {
        drawIcon(ctx, in: CGRect(x: 0, y: 0, width: s, height: s))
    } else {
        // macOS 图标：内容占 80%，圆角，底下一层浅阴影（纸色在浅色桌面上也看得出边）
        let rect = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        let shape = CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: CGColor(gray: 0, alpha: 0.28))
        ctx.addPath(shape); ctx.setFillColor(paper); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(shape); ctx.clip()
        drawIcon(ctx, in: rect)
        ctx.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func writeMacIconset(_ dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        try! render(base).write(to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
        try! render(base * 2).write(to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
    }
}

switch args.first {
case "--all":
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let iosIcon = root.appendingPathComponent("App/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
    try! render(1024, fullBleed: true).write(to: iosIcon)
    writeMacIconset(root.appendingPathComponent("App/macOS/Assets.xcassets/AppIcon.appiconset"))
    for size in [512, 180, 57] {   // 下载网页：页面上的图标、apple-touch-icon、iPhone 安装清单里的小图
        try! render(size, fullBleed: true).write(to: root.appendingPathComponent("site/icon-\(size).png"))
    }
    print("已重新生成：iPhone 图标、Mac 图标、下载网页图标")
case "--ios":
    let out = URL(fileURLWithPath: args.count > 1 ? args[1] : "AppIcon-1024.png")
    try! render(1024, fullBleed: true).write(to: out)
    print("icon written to \(out.path)")
default:
    let out = URL(fileURLWithPath: args.first ?? "AppIcon.iconset")
    writeMacIconset(out)
    print("icons written to \(out.path)")
}
