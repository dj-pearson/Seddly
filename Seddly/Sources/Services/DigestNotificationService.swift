import Foundation
@preconcurrency import UserNotifications

/// The daily summary and the app icon badge.
enum DigestNotificationService {
    struct Summary: Equatable, Sendable {
        var openCount: Int
        var overdueCount: Int
        var dueThisWeek: Int
        var toReview: Int

        /// Nil when there is nothing worth a notification.
        var body: String? {
            var parts: [String] = []
            if overdueCount > 0 { parts.append(String(localized: "\(overdueCount) overdue")) }
            if dueThisWeek > 0 { parts.append(String(localized: "\(dueThisWeek) due in the next 7 days")) }
            if toReview > 0 { parts.append(String(localized: "\(toReview) waiting for your review")) }
            if parts.isEmpty { return openCount > 0 ? String(localized: "\(openCount) open, none due this week.") : nil }
            return parts.joined(separator: ", ")
        }
    }

    private static let identifier = "daily-digest"
    private static let timeKey = "dailyDigestTime"

    static var time: DateComponents {
        get {
            let stored = AppGroupDefaults.store.dictionary(forKey: timeKey) as? [String: Int]
            return DateComponents(hour: stored?["hour"] ?? 20, minute: stored?["minute"] ?? 0)
        }
        set { AppGroupDefaults.store.set(["hour": newValue.hour ?? 20, "minute": newValue.minute ?? 0], forKey: timeKey) }
    }

    /// Schedules the next digest with today's numbers. It does not repeat:
    /// tomorrow the numbers would be wrong. Each pass, in the foreground or in
    /// the background, replaces it.
    static func update(_ summary: Summary, isEnabled: Bool = AppGroupDefaults.notificationsEnabled) {
        let center = UNUserNotificationCenter.current()
        guard isEnabled, let body = summary.body else {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your open commitments")
        content.body = body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) { @Sendable error in
            guard let error else { return }
            AppLogger.notifications.error("Digest not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func updateBadge(overdue count: Int) async {
        do {
            try await UNUserNotificationCenter.current().setBadgeCount(count)
        } catch {
            AppLogger.notifications.info("Badge not set: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Tells the user about screenshots found in the background.
    static func announceFindings(added: Int, toReview: Int) {
        guard AppGroupDefaults.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        if toReview > 0 {
            content.title = String(localized: "Possible commitments found")
            content.body = String(localized: "\(toReview) to check. Open Seddly to review.")
        } else if added > 0 {
            content.title = String(localized: "New in your ledger")
            content.body = String(localized: "Seddly found \(added) commitments in your screenshots.")
        } else {
            return
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: "background-result", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { @Sendable _ in }
    }
}
