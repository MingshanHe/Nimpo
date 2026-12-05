import SwiftUI
import NimpoCore

/// 配色沿用原型：纸色底、朱红强调、靛蓝辅助。
public enum Theme {
    public static let paper = Color(hex: 0xF6F3EC)
    public static let sidebar = Color(hex: 0xEEE9DE)
    public static let line = Color(hex: 0xE2DCCF)
    public static let ink = Color(hex: 0x1E2227)
    public static let ink2 = Color(hex: 0x5C6068)
    public static let ink3 = Color(hex: 0x8A8D93)
    public static let vermilion = Color(hex: 0xC8432B)
    public static let indigo = Color(hex: 0x2E4A72)
    public static let green = Color(hex: 0x3F8F5B)
    public static let greenDark = Color(hex: 0x2C6B43)
    public static let okBg = Color(hex: 0xE2F1E6)
    public static let badBg = Color(hex: 0xFAE6E2)
    public static let card = Color.white
    public static let amber = Color(hex: 0xB7791F)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension Font {
    /// 日文用日本字体，避免汉字显示成中文字形。
    public static func jp(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Hiragino Sans", size: size).weight(weight)
    }
}

public struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.vermilion
    public init(color: Color = Theme.vermilion) { self.color = color }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.vertical, 12).padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(color.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Rectangle())
            .modifier(DimWhenDisabled())
    }
}

/// 不能点的按钮变淡。
struct DimWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) var isEnabled
    func body(content: Content) -> some View { content.opacity(isEnabled ? 1 : 0.4) }
}

public struct SecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 10).padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 10).fill(configuration.isPressed ? Theme.sidebar : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            .contentShape(Rectangle())
            .modifier(DimWhenDisabled())
    }
}

public struct ChipButtonStyle: ButtonStyle {
    var selected = false
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 8).padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.indigo.opacity(0.12) : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.indigo : Theme.line, lineWidth: selected ? 1.5 : 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }

    /// 只在 Mac 上加键盘快捷键（iPhone 上没有键盘时不影响）。
    @ViewBuilder func macShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = [], enabled: Bool = true) -> some View {
        #if os(macOS)
        if enabled { self.keyboardShortcut(key, modifiers: modifiers) } else { self }
        #else
        self
        #endif
    }
}

struct SectionTitle: View {
    let text: String
    var sub: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
            if let sub { Text(sub).font(.system(size: 13)).foregroundStyle(Theme.ink2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 键帽样式的小标记，用来提示 Mac 快捷键。
struct KeyCap: View {
    let text: String
    var body: some View {
        #if os(macOS)
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.ink2)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.paper))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line))
        #else
        EmptyView()
        #endif
    }
}

/// 自动换行的横向排列（注音句子、拼块）。
public struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading

    public init(spacing: CGFloat = 6, lineSpacing: CGFloat = 6, alignment: HorizontalAlignment = .leading) {
        self.spacing = spacing; self.lineSpacing = lineSpacing; self.alignment = alignment
    }

    func rows(_ subviews: Subviews, width: CGFloat) -> [[(Int, CGSize)]] {
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((i, s))
            x += s.width + spacing
        }
        return rows
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rs = rows(subviews, width: width)
        var h: CGFloat = 0, w: CGFloat = 0
        for (n, r) in rs.enumerated() {
            let rh = r.map(\.1.height).max() ?? 0
            h += rh + (n > 0 ? lineSpacing : 0)
            w = max(w, r.map(\.1.width).reduce(0, +) + spacing * CGFloat(max(0, r.count - 1)))
        }
        return CGSize(width: proposal.width ?? w, height: h)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for r in rows(subviews, width: bounds.width) {
            let rh = r.map(\.1.height).max() ?? 0
            let rw = r.map(\.1.width).reduce(0, +) + spacing * CGFloat(max(0, r.count - 1))
            var x = bounds.minX
            if alignment == .center { x += (bounds.width - rw) / 2 }
            for (i, s) in r {
                subviews[i].place(at: CGPoint(x: x, y: y + (rh - s.height)), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += rh + lineSpacing
        }
    }
}

/// 带注音的日语：只给汉字部分标读音（お持ち → 持 上标 も）。
public struct FuriganaText: View {
    let tokens: [Token]
    var size: CGFloat
    var showReading: Bool
    var color: Color
    var weight: Font.Weight
    var alignment: HorizontalAlignment

    public init(_ tokens: [Token], size: CGFloat = 22, showReading: Bool = true, color: Color = Theme.ink,
                weight: Font.Weight = .regular, alignment: HorizontalAlignment = .leading) {
        self.tokens = tokens; self.size = size; self.showReading = showReading; self.color = color
        self.weight = weight; self.alignment = alignment
    }

    public var body: some View {
        FlowLayout(spacing: 0, lineSpacing: 4, alignment: alignment) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                VStack(spacing: 0) {
                    Text(showReading ? (seg.ruby ?? " ") : " ")
                        .font(.jp(size * 0.42))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .fixedSize()
                    Text(seg.text).font(.jp(size, weight)).foregroundStyle(color).fixedSize()
                }
            }
        }
    }

    struct Segment { var text: String; var ruby: String? }

    var segments: [Segment] {
        var out: [Segment] = []
        for t in tokens {
            guard t.hasKanji || t.surface.contains(where: { $0.isNumber || ($0.isASCII && $0.isLetter) }) else {
                // 纯假名：按字拆开，换行更自然
                for c in t.surface { out.append(Segment(text: String(c), ruby: nil)) }
                continue
            }
            out.append(contentsOf: FuriganaText.split(surface: t.surface, reading: t.reading))
        }
        return out
    }

    /// 去掉前后相同的假名，只给中间的汉字标读音。
    static func split(surface: String, reading: String) -> [Segment] {
        var s = Array(surface), r = Array(KanaText.hiragana(reading))
        var prefix = "", suffix = ""
        while let a = s.first, let b = r.first, KanaText.isKana(a), KanaText.hiragana(String(a)) == String(b), s.count > 1 {
            prefix.append(a); s.removeFirst(); r.removeFirst()
        }
        while let a = s.last, let b = r.last, KanaText.isKana(a), KanaText.hiragana(String(a)) == String(b), s.count > 1 {
            suffix = String(a) + suffix; s.removeLast(); r.removeLast()
        }
        var out: [Segment] = prefix.map { Segment(text: String($0), ruby: nil) }
        out.append(Segment(text: String(s), ruby: r.isEmpty ? nil : String(r)))
        out += suffix.map { Segment(text: String($0), ruby: nil) }
        return out
    }
}

/// 进度环。
struct GoalRing: View {
    let value: Int
    let goal: Int
    var size: CGFloat = 54
    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: 6)
            Circle().trim(from: 0, to: min(1, CGFloat(value) / CGFloat(max(goal, 1))))
                .stroke(value >= goal ? Theme.green : Theme.vermilion, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(value)/\(goal)").font(.system(size: size * 0.24, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
        }
        .frame(width: size, height: size)
    }
}

struct ProgressBar: View {
    let value: Double
    var color: Color = Theme.vermilion
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(color).frame(width: max(8, g.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.25), value: value)
    }
}
