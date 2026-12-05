import Foundation

/// 按本地时区算“哪一天”。凌晨 4 点前算前一天，熬夜学不会被算到第二天。
public struct DayClock: Sendable {
    public var calendar: Calendar
    public var dayStartHour: Int

    public init(calendar: Calendar = .current, dayStartHour: Int = 4) {
        var c = calendar
        c.firstWeekday = 2  // 周一
        self.calendar = c
        self.dayStartHour = dayStartHour
    }

    /// 形如 2026-12-04 的日期键。
    public func dayKey(_ date: Date) -> String {
        let shifted = date.addingTimeInterval(TimeInterval(-dayStartHour * 3600))
        let c = calendar.dateComponents([.year, .month, .day], from: shifted)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public func startOfDay(_ date: Date) -> Date {
        let shifted = date.addingTimeInterval(TimeInterval(-dayStartHour * 3600))
        return calendar.startOfDay(for: shifted).addingTimeInterval(TimeInterval(dayStartHour * 3600))
    }

    public func endOfDay(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: startOfDay(date))!
    }

    public func addDays(_ n: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: n, to: date)!
    }

    /// 周一开始的“周键”，用来判断每周一天的机动日。
    public func weekKey(_ date: Date) -> String {
        let shifted = date.addingTimeInterval(TimeInterval(-dayStartHour * 3600))
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: shifted)
        return String(format: "%04d-W%02d", c.yearForWeekOfYear!, c.weekOfYear!)
    }

    public func date(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var dc = DateComponents(); dc.year = parts[0]; dc.month = parts[1]; dc.day = parts[2]; dc.hour = dayStartHour
        return calendar.date(from: dc)
    }

    public func hour(_ date: Date) -> Int { calendar.component(.hour, from: date) }
}

/// 可复现的随机数（测试和出题用）。
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
