import SwiftUI
import WidgetKit

/// 主屏和锁屏小组件：连续天数、今天完成几个单元、待复习几张。数据由 App 写在 App Group 里的 widget.json。
struct WidgetData: Codable {
    var streak: Int
    var due: Int
    var today: Int
    var goal: Int
    var updated: Double

    /// App 上次写入不是“今天”（凌晨 4 点换天）时，今天的单元数归零。
    var todayNow: Int {
        func dayKey(_ d: Date) -> String {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
            return f.string(from: d.addingTimeInterval(-4 * 3600))
        }
        return dayKey(Date(timeIntervalSince1970: updated)) == dayKey(Date()) ? today : 0
    }

    static let sample = WidgetData(streak: 6, due: 12, today: 2, goal: 4, updated: Date().timeIntervalSince1970)

    static func load() -> WidgetData? {
        let group = (Bundle.main.object(forInfoDictionaryKey: "NimpoAppGroup") as? String) ?? "group.com.nimpo.japanese"
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let d = try? Data(contentsOf: dir.appendingPathComponent("Nimpo/widget.json")) else { return nil }
        return try? JSONDecoder().decode(WidgetData.self, from: d)
    }
}

struct NimpoEntry: TimelineEntry {
    let date: Date
    let data: WidgetData?
}

struct NimpoProvider: TimelineProvider {
    func placeholder(in context: Context) -> NimpoEntry { NimpoEntry(date: Date(), data: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (NimpoEntry) -> Void) {
        completion(NimpoEntry(date: Date(), data: WidgetData.load() ?? .sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NimpoEntry>) -> Void) {
        // App 每次学完都会让小组件刷新；这里再每小时自己刷新一次（过了凌晨 4 点今天的数归零）
        let entry = NimpoEntry(date: Date(), data: WidgetData.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(3600))))
    }
}

private let vermilion = Color(red: 0xC8 / 255, green: 0x43 / 255, blue: 0x2B / 255)
private let paper = Color(red: 0xF6 / 255, green: 0xF3 / 255, blue: 0xEC / 255)
private let ink = Color(red: 0x1E / 255, green: 0x22 / 255, blue: 0x27 / 255)
private let ink2 = Color(red: 0x5C / 255, green: 0x60 / 255, blue: 0x68 / 255)
private let green = Color(red: 0x3F / 255, green: 0x8F / 255, blue: 0x5B / 255)

struct NimpoWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: NimpoEntry

    var body: some View {
        Group {
            if let d = entry.data {
                switch family {
                case .accessoryCircular: circular(d)
                case .accessoryRectangular: rectangular(d)
                case .accessoryInline: Text("连续 \(d.streak) 天 · 复习 \(d.due)")
                default: small(d)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nimpo 日语").font(.headline)
                    Text("打开 App 学一节，这里会显示进度").font(.caption).foregroundStyle(ink2)
                }
            }
        }
        .widgetURL(URL(string: "nimpo://continue"))
        .containerBackground(for: .widget) {
            if family == .systemSmall || family == .systemMedium { paper } else { Color.clear }
        }
    }

    func small(_ d: WidgetData) -> some View {
        let done = d.todayNow >= d.goal
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").foregroundStyle(vermilion)
                Text("\(d.streak) 天").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(ink)
            }
            Spacer(minLength: 0)
            Text(done ? "今天完成了" : "今天 \(d.todayNow)/\(d.goal) 单元")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(done ? green : ink)
            ProgressView(value: Double(min(d.todayNow, d.goal)), total: Double(max(d.goal, 1)))
                .tint(done ? green : vermilion)
            Text(d.due > 0 ? "待复习 \(d.due) 张" : "没有到期的复习").font(.system(size: 12)).foregroundStyle(ink2)
        }
    }

    func circular(_ d: WidgetData) -> some View {
        Gauge(value: Double(min(d.todayNow, d.goal)), in: 0...Double(max(d.goal, 1))) {
            Image(systemName: "flame.fill")
        } currentValueLabel: {
            Text("\(d.todayNow)")
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }

    func rectangular(_ d: WidgetData) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("连续 \(d.streak) 天").font(.headline)
            Text("今天 \(d.todayNow)/\(d.goal) 单元")
            Text(d.due > 0 ? "待复习 \(d.due) 张" : "没有到期的复习")
        }
        .font(.caption)
    }
}

struct NimpoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NimpoWidget", provider: NimpoProvider()) { entry in
            NimpoWidgetView(entry: entry)
        }
        .configurationDisplayName("Nimpo 日语")
        .description("连续天数、今天的进度和待复习数。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct NimpoWidgets: WidgetBundle {
    var body: some Widget { NimpoWidget() }
}
