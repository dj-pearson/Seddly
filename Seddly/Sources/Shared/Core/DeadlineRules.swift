import Foundation

enum UrgencyLevel: Sendable, Equatable {
    case overdue, approaching, safe, none
}

/// The one definition of "open", "overdue" and "approaching" for the app,
/// widget, watch, Siri, share sheet and notifications.
///
/// Deadlines are day-granular: every way to enter one (date picker, AI,
/// on-device parser, API) carries a calendar day, so a commitment is overdue
/// only once that whole day has ended in the user's calendar.
enum DeadlineRules {
    static let approachingWindowDays = 6

    /// Deadlines are stored at local noon so that a small time-zone change
    /// does not move them to the neighbouring day.
    static func normalized(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }

    /// First instant at which the deadline counts as missed.
    static func overdueInstant(for deadline: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: deadline)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    static func isPast(_ deadline: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        now >= overdueInstant(for: deadline, calendar: calendar)
    }

    static func isOverdue(
        status: CommitmentStatus,
        deadline: Date?,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Bool {
        switch status {
        case .overdue: return true
        case .pending: return deadline.map { isPast($0, now: now, calendar: calendar) } ?? false
        case .fulfilled, .disputed, .dismissed: return false
        }
    }

    /// Whole calendar days from today to the deadline. Negative once missed.
    static func daysUntil(_ deadline: Date, now: Date = .now, calendar: Calendar = .current) -> Int {
        let from = calendar.startOfDay(for: now)
        let to = calendar.startOfDay(for: deadline)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    static func urgency(
        status: CommitmentStatus,
        deadline: Date?,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> UrgencyLevel {
        guard status.isOpen else { return .none }
        if isOverdue(status: status, deadline: deadline, now: now, calendar: calendar) { return .overdue }
        guard let deadline else { return .none }
        return daysUntil(deadline, now: now, calendar: calendar) <= approachingWindowDays ? .approaching : .safe
    }

    /// Status a commitment should hold after time passes or its deadline is
    /// edited. Only moves between `pending` and `overdue`; a decision the user
    /// made (fulfilled, disputed, dismissed) is never touched.
    static func reconciledStatus(
        status: CommitmentStatus,
        deadline: Date?,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> CommitmentStatus {
        guard let deadline, status.isOpen else { return status }
        return isPast(deadline, now: now, calendar: calendar) ? .overdue : .pending
    }

    /// When to remind. Fires at 09:00 one day before the deadline, and at
    /// 09:00 on the first day it is overdue. Instants already gone are nil.
    struct ReminderPlan: Equatable, Sendable {
        var approaching: Date?
        var overdue: Date?
    }

    static func reminderPlan(
        status: CommitmentStatus,
        deadline: Date?,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReminderPlan {
        guard status.isOpen, let deadline else { return ReminderPlan() }
        func nineAM(_ dayOffset: Int) -> Date? {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: deadline)),
                  let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                  fire > now else { return nil }
            return fire
        }
        return ReminderPlan(approaching: nineAM(-1), overdue: nineAM(1))
    }

    /// How to name a deadline to a person: "tomorrow", "Friday" or a date.
    enum DayName: Equatable, Sendable {
        case today, tomorrow, yesterday, weekday, date
    }

    static func dayName(for deadline: Date, now: Date = .now, calendar: Calendar = .current) -> DayName {
        switch daysUntil(deadline, now: now, calendar: calendar) {
        case 0: .today
        case 1: .tomorrow
        case -1: .yesterday
        // A week or more away, the weekday alone would be ambiguous.
        case -6 ... 6: .weekday
        default: .date
        }
    }
}
