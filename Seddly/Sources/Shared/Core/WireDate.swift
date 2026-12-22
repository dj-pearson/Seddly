import Foundation

/// ISO 8601 for the wire. Postgres returns microseconds and a numeric offset
/// ("2026-03-25T10:00:00.123456+00:00"), which `ISO8601DateFormatter` does not
/// reliably accept, so both directions are explicit.
enum WireDate {
    static func string(_ date: Date) -> String {
        let milliseconds = (date.timeIntervalSince1970 * 1_000).rounded()
        let whole = Date(timeIntervalSince1970: (milliseconds / 1_000).rounded(.down))
        let fraction = Int(milliseconds - whole.timeIntervalSince1970 * 1_000)
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: whole)
        return pad(c.year, 4) + "-" + pad(c.month) + "-" + pad(c.day) + "T"
            + pad(c.hour) + ":" + pad(c.minute) + ":" + pad(c.second) + "." + pad(fraction, 3) + "Z"
    }

    static func date(_ text: String) -> Date? {
        let pattern = /([0-9]{4})-([0-9]{2})-([0-9]{2})[T ]([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\.([0-9]+))?(Z|z|[+-][0-9]{2}(?::?[0-9]{2})?)?/
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        let o = match.output
        let components = DateComponents(
            year: Int(o.1), month: Int(o.2), day: Int(o.3), hour: Int(o.4), minute: Int(o.5), second: Int(o.6)
        )
        guard let base = utc.date(from: components) else { return nil }
        let fraction = o.7.flatMap { Double("0." + $0) } ?? 0
        return base.addingTimeInterval(fraction - offset(o.8))
    }

    /// "yyyy-MM-dd" as the AI returns it: a calendar day in the user's zone.
    static func day(_ text: String, calendar: Calendar = .current) -> Date? {
        guard let match = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})(?:T.*)?/),
              let year = Int(match.output.1), let month = Int(match.output.2), let day = Int(match.output.3),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let calendar = calendar.asGregorian
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        guard calendar.component(.day, from: date) == day else { return nil }
        return DeadlineRules.normalized(date, calendar: calendar)
    }

    private static func offset(_ text: Substring?) -> TimeInterval {
        guard let text, let sign = text.first, sign == "+" || sign == "-" else { return 0 }
        let digits = text.dropFirst().filter(\.isNumber)
        let hours = Double(digits.prefix(2)) ?? 0
        let minutes = Double(digits.dropFirst(2)) ?? 0
        return (hours * 3_600 + minutes * 60) * (sign == "-" ? -1 : 1)
    }

    private static func pad(_ value: Int?, _ width: Int = 2) -> String {
        let text = String(value ?? 0)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()
}

extension Calendar {
    /// The same place and week, counting Gregorian years. On a phone set to the
    /// Buddhist or Japanese calendar, 2030 would otherwise be read as a year in
    /// the distant past.
    var asGregorian: Calendar {
        guard identifier != .gregorian else { return self }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }
}
