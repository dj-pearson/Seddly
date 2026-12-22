import Foundation

/// "Due Friday, 2 days late". Used by the ledger and the widget, so that they
/// always agree.
enum DeadlineText {
    static func text(for deadline: Date?, status: CommitmentStatus, now: Date = .now) -> String {
        guard let deadline else { return String(localized: "No deadline") }
        let due = due(deadline, now: now)
        guard DeadlineRules.isOverdue(status: status, deadline: deadline, now: now) else { return due }
        let days = -DeadlineRules.daysUntil(deadline, now: now)
        guard days > 0 else { return due }
        let late = String(localized: "\(days) days late")
        return String(localized: "\(due), \(late)")
    }

    private static func due(_ deadline: Date, now: Date) -> String {
        switch DeadlineRules.dayName(for: deadline, now: now) {
        case .today: return String(localized: "Due today")
        case .tomorrow: return String(localized: "Due tomorrow")
        case .yesterday: return String(localized: "Due yesterday")
        case .weekday:
            let day = deadline.formatted(.dateTime.weekday(.wide))
            return String(localized: "Due \(day)")
        case .date:
            let isThisYear = Calendar.current.isDate(deadline, equalTo: now, toGranularity: .year)
            let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
            let day = deadline.formatted(isThisYear ? format : format.year())
            return String(localized: "Due \(day)")
        }
    }
}
