import Foundation
import UserNotifications
import NimpoCore

/// 本地提醒：接下来 7 天、每天两个时段；今天的目标完成了就不提醒今天。
public enum Reminders {
    public static func requestPermission() async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    public static func status() async -> UNAuthorizationStatus {
        guard Bundle.main.bundleIdentifier != nil else { return .denied }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @MainActor
    public static func reschedule(learner: Learner) async {
        // 不在 .app 里运行（swift run）时通知中心不可用；截图的演示模式不弹授权
        guard Bundle.main.bundleIdentifier != nil, !AppModel.demo else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<20).map { "nimpo-reminder-\($0)" })
        let s = learner.settings
        #if os(macOS)
        let enabled = s.reminderEnabled && s.macReminderEnabled
        #else
        let enabled = s.reminderEnabled
        #endif
        guard enabled else { return }
        var allowed = await status() == .authorized
        if !allowed { allowed = await requestPermission() }
        guard allowed else { return }
        let hours = s.autoReminderHours ? learner.suggestedReminderHours() : s.reminderHours
        let doneToday = learner.todayUnits >= s.dailyGoal
        let now = learner.now()
        let cal = Calendar.current
        var n = 0
        for day in 0..<7 {
            guard let date = cal.date(byAdding: .day, value: day, to: now) else { continue }
            if day == 0 && doneToday { continue }
            for h in hours.prefix(2) {
                var dc = cal.dateComponents([.year, .month, .day], from: date)
                dc.hour = h; dc.minute = 0
                guard let fire = cal.date(from: dc), fire > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = "该学日语了"
                let due = learner.dueCards(at: fire).count
                let left = max(0, s.dailyGoal - (day == 0 ? learner.todayUnits : 0))
                content.body = due > 0 ? "复习 \(min(due, Learner.maxReviewsPerDay)) 张 · 今天还差 \(left) 个单元" : "今天还差 \(left) 个单元，1 分钟闪练也能保住连续记录"
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: dc, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: "nimpo-reminder-\(n)", content: content, trigger: trigger))
                n += 1
            }
        }
    }
}
