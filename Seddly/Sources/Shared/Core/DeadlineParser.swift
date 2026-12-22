import Foundation

/// Finds the date a promise is due in English text.
///
/// Written with plain regular expressions rather than `NSDataDetector` so the
/// same code runs, and is tested, on Linux and on device. All results are
/// calendar days relative to the moment the screenshot was taken, not to the
/// moment it is processed.
struct DeadlineParser: Sendable {
    var reference: Date
    var calendar: Calendar
    /// True where "4/3" means 4 March.
    var dayFirst: Bool

    init(reference: Date, calendar: Calendar = .current, dayFirst: Bool? = nil) {
        self.reference = reference
        self.calendar = calendar.asGregorian
        self.dayFirst = dayFirst ?? Self.localePrefersDayFirst(calendar.locale ?? .current)
    }

    static func localePrefersDayFirst(_ locale: Locale) -> Bool {
        guard let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale),
              let day = format.firstIndex(of: "d"),
              let month = format.firstIndex(of: "M") else { return false }
        return day < month
    }

    /// The most likely deadline: a date introduced by "by", "before", "due"
    /// and similar wins over one that is merely mentioned.
    func deadline(in text: String) -> Date? {
        let lower = Self.normalize(text)
        let found = candidates(in: lower)
        let best = found.min { a, b in
            if a.hasCue != b.hasCue { return a.hasCue }
            return a.position < b.position
        }
        return best.map { DeadlineRules.normalized($0.date, calendar: calendar) }
    }

    // MARK: - Candidates

    private struct Candidate {
        var date: Date
        var position: Int
        var hasCue: Bool
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private func candidates(in text: String) -> [Candidate] {
        var result: [Candidate] = []

        func add(_ range: Range<String.Index>, _ date: Date?) {
            guard let date else { return }
            let before = text[..<range.lowerBound].suffix(24)
            // "last Friday" and "since Monday" describe the past.
            if before.contains(/\b(last|since|this past|yesterday,?)\s+$/) { return }
            let cue = before.contains(
                /\b(by|before|until|till|no later than|due|due on|on or before|deadline(?: is)?:?|within|in|arrives?|arriving|deliver(?:ed|y)?|expected|eta:?)\s+(?:the\s+|end of\s+)?$/
            )
            result.append(Candidate(
                date: date,
                position: text.distance(from: text.startIndex, to: range.lowerBound),
                hasCue: cue
            ))
        }

        for match in text.matches(of: /\b(20[0-9]{2})-([0-9]{1,2})-([0-9]{1,2})\b/) {
            add(match.range, day(year: Int(match.output.1), month: Int(match.output.2), day: Int(match.output.3)))
        }

        for match in text.matches(of: /(?:^|[^0-9\/$.])([0-9]{1,2})\/([0-9]{1,2})(?:\/([0-9]{4}|[0-9]{2}))?(?![0-9\/%])/) {
            add(match.range, numeric(match.output.1, match.output.2, year: match.output.3))
        }

        let monthFirst = #/
            \b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?
            |july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?
            \s+([0-9]{1,2})(?:st|nd|rd|th)?(?![0-9:])(?:,?\s+(20[0-9]{2}))?
        /#
        for match in text.matches(of: monthFirst) {
            add(match.range, named(month: match.output.1, day: match.output.2, year: match.output.3))
        }

        let dayFirstNamed = #/
            \b([0-9]{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?
            (jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?
            |july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b
            (?:,?\s+(20[0-9]{2}))?
        /#
        for match in text.matches(of: dayFirstNamed) {
            add(match.range, named(month: match.output.2, day: match.output.1, year: match.output.3))
        }

        for match in text.matches(of: /\bthe\s+([0-9]{1,2})(?:st|nd|rd|th)\b(?!\s+(?:of|floor|time|street|st|ave))/) {
            add(match.range, dayOfMonth(Int(match.output.1)))
        }

        // Spaces don't count in this form, so real ones are escaped.
        let countedUnits = #/
            \b(?:in|within)\s+(?:the\s+next\s+)?
            ([0-9]{1,3}|an?|one|two|three|four|five|six|seven|ten|couple\ of|a\ couple\ of|a\ few)
            (?:\s*(?:-|to)\s*([0-9]{1,3}))?\s+
            (business\s+|working\s+)?(hour|day|week|month)s?\b
        /#
        for match in text.matches(of: countedUnits) {
            let upper = match.output.2.flatMap { Int($0) } ?? Self.count(match.output.1)
            let date = relative(count: upper, unit: match.output.4, business: match.output.3 != nil)
            add(match.range, date)
            // "within 5 days" carries its own cue.
            if date != nil, !result.isEmpty { result[result.count - 1].hasCue = true }
        }

        for match in text.matches(of: /\bday after tomorrow\b/) { add(match.range, plus(days: 2)) }
        for match in text.matches(of: /\btomorrow\b/) where !text[..<match.range.lowerBound].hasSuffix("day after ") {
            add(match.range, plus(days: 1))
        }
        for match in text.matches(of: /\b(?:today|tonight|end of (?:the )?day|eod|close of business|cob)\b/) {
            // "end of day Friday" is about Friday, not today.
            let after = text[match.range.upperBound...].prefix(16)
            if after.contains(/^\s+(?:on\s+)?(?:mon|tue|wed|thu|fri|sat|sun|tomorrow|[0-9])/) { continue }
            add(match.range, plus(days: 0))
        }

        for match in text.matches(of: /\b(?:(next|this|coming)\s+)?(mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b(?!\s+[0-9]{1,2}\/)/) {
            add(match.range, weekday(match.output.2, qualifier: match.output.1))
        }

        for match in text.matches(of: /\b(?:end of (?:the |this )?week|eow|later this week|this week)\b/) {
            add(match.range, endOfWeek(weeksAhead: 0))
        }
        for match in text.matches(of: /\b(?:end of )?next week\b/) { add(match.range, endOfWeek(weeksAhead: 1)) }
        for match in text.matches(of: /\b(?:end of (?:the |this )?month|eom|this month)\b/) {
            add(match.range, endOfMonth(monthsAhead: 0))
        }
        for match in text.matches(of: /\b(?:end of )?next month\b/) { add(match.range, endOfMonth(monthsAhead: 1)) }

        return result
    }

    // MARK: - Resolution

    private var today: Date { calendar.startOfDay(for: reference) }

    private func plus(days: Int) -> Date? {
        calendar.date(byAdding: .day, value: days, to: today)
    }

    private func day(year: Int?, month: Int?, day: Int?) -> Date? {
        guard let year, let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else { return nil }
        // Rejects 2/30, which Calendar would roll into March.
        let check = calendar.dateComponents([.month, .day], from: date)
        return check.month == month && check.day == day ? date : nil
    }

    /// Dates without a year mean the nearest sensible one: a promise made in
    /// December for "January 5" is next year, but one a few weeks old is late.
    private func inferYear(month: Int, day dayNumber: Int) -> Date? {
        let year = calendar.component(.year, from: reference)
        guard let date = day(year: year, month: month, day: dayNumber) else { return nil }
        if let cutoff = plus(days: -60), date < cutoff {
            return day(year: year + 1, month: month, day: dayNumber)
        }
        return date
    }

    private func numeric(_ first: Substring, _ second: Substring, year: Substring?) -> Date? {
        guard let a = Int(first), let b = Int(second) else { return nil }
        // "24/7" is an idiom, not 24 July.
        if a == 24, b == 7, year == nil { return nil }
        // A value above 12 settles the order regardless of locale.
        let monthIsFirst = a > 12 ? false : (b > 12 ? true : !dayFirst)
        let month = monthIsFirst ? a : b
        let dayNumber = monthIsFirst ? b : a
        guard (1...12).contains(month) else { return nil }
        guard let year, let value = Int(year) else { return inferYear(month: month, day: dayNumber) }
        return day(year: value < 100 ? 2000 + value : value, month: month, day: dayNumber)
    }

    private func named(month: Substring, day dayText: Substring, year: Substring?) -> Date? {
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let index = names.firstIndex(of: String(month.prefix(3))), let dayNumber = Int(dayText) else { return nil }
        if let year, let value = Int(year) { return day(year: value, month: index + 1, day: dayNumber) }
        return inferYear(month: index + 1, day: dayNumber)
    }

    private func dayOfMonth(_ dayNumber: Int?) -> Date? {
        guard let dayNumber else { return nil }
        let now = calendar.dateComponents([.year, .month], from: reference)
        guard let year = now.year, let month = now.month else { return nil }
        if let date = day(year: year, month: month, day: dayNumber), date >= today { return date }
        return month == 12
            ? day(year: year + 1, month: 1, day: dayNumber)
            : day(year: year, month: month + 1, day: dayNumber)
    }

    private static func count(_ text: Substring) -> Int? {
        if let number = Int(text) { return number }
        switch text {
        case "a", "an", "one": return 1
        case "two", "couple of", "a couple of": return 2
        case "three", "a few": return 3
        case "four": return 4
        case "five": return 5
        case "six": return 6
        case "seven": return 7
        case "ten": return 10
        default: return nil
        }
    }

    private func relative(count: Int?, unit: Substring, business: Bool) -> Date? {
        guard let count, count > 0 else { return nil }
        switch unit {
        case "hour": return calendar.date(byAdding: .hour, value: count, to: reference)
        case "week": return plus(days: count * 7)
        case "month": return calendar.date(byAdding: .month, value: count, to: today)
        default: return business ? businessDays(count) : plus(days: count)
        }
    }

    private func businessDays(_ count: Int) -> Date? {
        var remaining = count
        var date = today
        while remaining > 0 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            date = next
            let weekday = calendar.component(.weekday, from: date)
            if weekday != 1 && weekday != 7 { remaining -= 1 }
        }
        return date
    }

    /// "Friday" is the next Friday, today included. "Next Friday" is the
    /// Friday of the following week.
    private func weekday(_ name: Substring, qualifier: Substring?) -> Date? {
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        guard let index = names.firstIndex(of: String(name.prefix(3))) else { return nil }
        let current = calendar.component(.weekday, from: reference)
        var offset = (index + 1 - current + 7) % 7
        if qualifier == "next" {
            // Weeks are counted from Monday, matching everyday English.
            let mondayBased = { (weekday: Int) in (weekday + 5) % 7 }
            offset = 7 - mondayBased(current) + mondayBased(index + 1)
        }
        return plus(days: offset)
    }

    /// Working-week reading: the week ends on Friday. On a weekend it means
    /// the week that is about to start.
    private func endOfWeek(weeksAhead: Int) -> Date? {
        let current = calendar.component(.weekday, from: reference)
        let toFriday = (6 - current + 7) % 7
        let base = current == 7 ? 6 : toFriday
        let isWeekend = current == 1 || current == 7
        return plus(days: base + (isWeekend ? max(0, weeksAhead - 1) : weeksAhead) * 7)
    }

    private func endOfMonth(monthsAhead: Int) -> Date? {
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: reference)),
              let following = calendar.date(byAdding: .month, value: monthsAhead + 1, to: start) else { return nil }
        return calendar.date(byAdding: .day, value: -1, to: following)
    }
}
