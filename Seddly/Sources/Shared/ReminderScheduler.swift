import Foundation
@preconcurrency import UserNotifications

/// What the scheduler needs to know about a commitment, safe to send between
/// actors.
struct ReminderSnapshot: Equatable, Sendable {
    var id: UUID
    var entityName: String
    var summary: String
    var status: CommitmentStatus
    var deadline: Date?
}

/// Owns every deadline reminder.
///
/// There is one entry point, `reconcile`, which makes the scheduled reminders
/// match the ledger. It runs after every create, edit, status change, delete,
/// sync and settings change, so no caller has to add or cancel anything.
actor ReminderScheduler {
    static let shared = ReminderScheduler()

    enum Identifier {
        static let approaching = "approaching-"
        static let overdue = "overdue-"
        static let custom = "custom-"
    }

    /// iOS keeps only the 64 soonest requests per app.
    static let systemLimit = 64
    /// Kept free for the daily digest and the background results.
    static let reservedForApp = 2
    /// Deadline reminders and those set by hand together.
    static var sharedCapacity: Int { systemLimit - reservedForApp }
    /// The rest is left for reminders the user sets by hand.
    static let maximumScheduled = 50

    /// How many deadline reminders fit next to those the user set by hand,
    /// with two places for the digest and background results.
    static func capacity(customReminders: Int) -> Int { max(0, min(maximumScheduled, sharedCapacity - customReminders)) }

    /// Why a reminder set by hand was refused.
    enum CustomReminderError: LocalizedError, Equatable {
        case inThePast
        case full

        var errorDescription: String? {
            switch self {
            case .inThePast: String(localized: "That time has already passed. Pick a time at least a minute from now.")
            case .full: String(localized: "Every reminder iOS allows is already taken by ones you set. Remove one from another commitment first.")
            }
        }
    }

    /// A request waiting in the notification center.
    struct Pending: Equatable, Sendable {
        var identifier: String
        var fireDate: Date?
    }

    /// Pure so it can be tested: which deadline reminders give way so that a
    /// reminder set by hand fits without pushing out the digest. The latest
    /// go first; `reconcile` brings them back when there is room.
    static func makeRoom(forCustom identifier: String, at date: Date, pending: [Pending], now: Date = .now) throws -> [String] {
        // The trigger matches to the minute, so a time within it never fires.
        guard date.timeIntervalSince(now) >= 60 else { throw CustomReminderError.inThePast }
        let isDeadline = { (id: String) in id.hasPrefix(Identifier.approaching) || id.hasPrefix(Identifier.overdue) }
        let managed = pending.filter {
            $0.identifier != identifier && (isDeadline($0.identifier) || $0.identifier.hasPrefix(Identifier.custom))
        }
        let excess = managed.count + 1 - sharedCapacity
        guard excess > 0 else { return [] }
        let deadlines = managed.filter { isDeadline($0.identifier) }
            .sorted { ($0.fireDate ?? .distantFuture) > ($1.fireDate ?? .distantFuture) }
        guard deadlines.count >= excess else { throw CustomReminderError.full }
        return deadlines.prefix(excess).map(\.identifier)
    }

    struct Request: Equatable, Sendable {
        var identifier: String
        var title: String
        var body: String
        var fireDate: Date
    }

    private var generation = 0

    func reconcile(_ commitments: [ReminderSnapshot], isEnabled: Bool = AppGroupDefaults.notificationsEnabled) async {
        generation += 1
        let current = generation
        let existing = await Self.pendingIdentifiers()
        // A newer call has fresher data and will finish the job.
        guard current == generation else { return }

        let openIDs = Set(commitments.filter(\.status.isOpen).map(\.id.uuidString))
        let muted = AppGroupDefaults.mutedReminders.filter { openIDs.contains(String($0.suffix(36))) }
        if muted != AppGroupDefaults.mutedReminders { AppGroupDefaults.mutedReminders = muted }
        let customs = existing.filter {
            $0.hasPrefix(Identifier.custom) && openIDs.contains(String($0.dropFirst(Identifier.custom.count)))
        }
        let wanted = isEnabled ? Self.requests(
            for: commitments, muted: muted, limit: Self.capacity(customReminders: customs.count),
            isPrivate: AppGroupDefaults.isAppLockOn
        ) : []
        let stale = Self.staleIdentifiers(existing: existing, wanted: wanted, openIDs: openIDs, isEnabled: isEnabled)
        Self.apply(removing: stale, adding: wanted)
    }

    /// Pure so it can be tested: which reminders should exist right now.
    static func requests(
        for commitments: [ReminderSnapshot],
        muted: Set<String> = [],
        limit: Int = maximumScheduled,
        isPrivate: Bool = false,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Request] {
        var requests: [Request] = []
        for item in commitments {
            let body = isPrivate ? privateBody : "\(item.entityName): \(item.summary)"
            let plan = DeadlineRules.reminderPlan(
                status: item.status, deadline: item.deadline, now: now, calendar: calendar
            )
            if let fire = plan.approaching {
                requests.append(Request(
                    identifier: Identifier.approaching + item.id.uuidString,
                    title: String(localized: "Due tomorrow"),
                    body: body,
                    fireDate: fire
                ))
            }
            if let fire = plan.overdue {
                requests.append(Request(
                    identifier: Identifier.overdue + item.id.uuidString,
                    title: String(localized: "Now overdue"),
                    body: body,
                    fireDate: fire
                ))
            }
        }
        return Array(requests.filter { !muted.contains($0.identifier) }.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }

    /// For people who lock the app. The text of a notification is visible to
    /// anyone who holds the phone.
    private static var privateBody: String { String(localized: "Open Seddly to see the commitment.") }

    static func staleIdentifiers(
        existing: [String],
        wanted: [Request],
        openIDs: Set<String>,
        isEnabled: Bool
    ) -> [String] {
        let wantedIDs = Set(wanted.map(\.identifier))
        return existing.filter { id in
            if id.hasPrefix(Identifier.approaching) || id.hasPrefix(Identifier.overdue) {
                return !wantedIDs.contains(id)
            }
            if id.hasPrefix(Identifier.custom) {
                return !isEnabled || !openIDs.contains(String(id.dropFirst(Identifier.custom.count)))
            }
            return false
        }
    }

    /// Cancels one reminder for good; without the note the next `reconcile`
    /// would schedule it again.
    static func cancel(_ identifier: String) {
        if !identifier.hasPrefix(Identifier.custom) { AppGroupDefaults.mutedReminders.insert(identifier) }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    // MARK: - Permission

    enum Permission: Sendable {
        case notAsked, denied, granted
    }

    static func permission() async -> Permission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .granted
        }
    }

    /// Asks only if the user has never been asked.
    @discardableResult
    static func requestPermissionIfNeeded() async -> Bool {
        switch await permission() {
        case .granted: return true
        case .denied: return false
        case .notAsked:
            do {
                return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            } catch {
                AppLogger.notifications.error("Permission request failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
    }

    /// A reminder at a time the user picked. Replaces an earlier one for the
    /// same commitment; `reconcile` removes it once the commitment is closed.
    /// Throws `CustomReminderError` for a time that has passed, or when every
    /// place iOS allows is taken by reminders set by hand.
    static func scheduleCustom(for id: UUID, title: String, body: String, at date: Date, now: Date = .now) async throws {
        let identifier = Identifier.custom + id.uuidString
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map {
            Pending(identifier: $0.identifier, fireDate: ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate())
        }
        let givingWay = try makeRoom(forCustom: identifier, at: date, pending: pending, now: now)
        if !givingWay.isEmpty { center.removePendingNotificationRequests(withIdentifiers: givingWay) }

        let isPrivate = AppGroupDefaults.isAppLockOn
        let request = Request(
            identifier: identifier,
            title: isPrivate ? String(localized: "Your reminder") : title,
            body: isPrivate ? privateBody : body,
            fireDate: date
        )
        try await center.add(notification(request))
    }

    // MARK: - Notification center

    private static func notification(_ item: Request) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireDate)
        return UNNotificationRequest(
            identifier: item.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }

    private static func pendingIdentifiers() async -> [String] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
    }

    private static func apply(removing stale: [String], adding wanted: [Request]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for item in wanted {
            center.add(notification(item)) { @Sendable error in
                guard let error else { return }
                AppLogger.notifications.error("Could not schedule a reminder: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
