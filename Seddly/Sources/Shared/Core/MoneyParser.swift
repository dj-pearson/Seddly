import Foundation
import RegexBuilder

struct MoneyAmount: Equatable, Sendable {
    var value: Decimal
    /// ISO 4217. A bare `$` is read as USD, the only currency the ledger stores.
    var currencyCode: String
}

/// Reads money without relying on `Double`, and without assuming that `.` is
/// always the decimal separator.
enum MoneyParser {
    /// Largest value the `dollar_amount` column (numeric(10,2)) can hold.
    static let maximum = Decimal(string: "99999999.99") ?? 99_999_999

    /// Parses what a person typed into an amount field. Returns nil when the
    /// text is not a single non-negative amount.
    static func parse(_ input: String) -> Decimal? {
        let stripped = input
            .replacingOccurrences(of: "USD", with: "", options: .caseInsensitive)
            .filter { !$0.isWhitespace && !"$€£¥".contains($0) }
        guard !stripped.isEmpty,
              stripped.allSatisfy({ ($0.isASCII && $0.isNumber) || ".,'’".contains($0) }) else { return nil }
        guard let value = number(from: stripped), value <= maximum else { return nil }
        return value
    }

    /// First amount mentioned in free text.
    static func firstAmount(in text: String) -> MoneyAmount? {
        let digits = /[0-9](?:[0-9.,'’]*[0-9])?/
        let symbolFirst = Regex {
            Capture { ChoiceOf { "$"; "€"; "£"; "US$" } }
            /\s?/
            Capture { digits }
            Capture { /\s?(?:[kK]\b|[mM]\b)?/ }
        }
        let codeFirst = /\b(USD|EUR|GBP)\s?([0-9](?:[0-9.,'’]*[0-9])?)()/
        let wordAfter = /(?i)\b([0-9](?:[0-9.,'’]*[0-9])?)\s?(dollars|bucks|usd|eur|euros?|gbp|pounds|€|£)/

        var found: [(Range<String.Index>, MoneyAmount)] = []
        if let match = text.firstMatch(of: symbolFirst),
           let value = number(from: String(match.output.2), suffix: String(match.output.3)) {
            found.append((match.range, MoneyAmount(value: value, currencyCode: code(String(match.output.1)))))
        }
        if let match = text.firstMatch(of: codeFirst), let value = number(from: String(match.output.2)) {
            found.append((match.range, MoneyAmount(value: value, currencyCode: String(match.output.1))))
        }
        if let match = text.firstMatch(of: wordAfter), let value = number(from: String(match.output.1)) {
            found.append((match.range, MoneyAmount(value: value, currencyCode: code(String(match.output.2)))))
        }
        return found
            .filter { $0.1.value > 0 && $0.1.value <= maximum }
            .min { $0.0.lowerBound < $1.0.lowerBound }?
            .1
    }

    private static func code(_ token: String) -> String {
        switch token.lowercased() {
        case "€", "eur", "euro", "euros": "EUR"
        case "£", "gbp", "pounds": "GBP"
        default: "USD"
        }
    }

    private static func number(from token: String, suffix: String) -> Decimal? {
        guard let base = number(from: token) else { return nil }
        switch suffix.trimmingCharacters(in: .whitespaces).lowercased() {
        case "k": return base * 1_000
        case "m": return base * 1_000_000
        default: return base
        }
    }

    /// The last separator is the decimal one unless it is followed by exactly
    /// three digits, which in money always marks a group ("1,200", "1.200").
    private static func number(from token: String) -> Decimal? {
        let cleaned = token.filter { !"'’".contains($0) }
        guard let last = cleaned.lastIndex(where: { $0 == "." || $0 == "," }) else {
            return cleaned.isEmpty ? nil : Decimal(string: cleaned, locale: posix)
        }
        let whole = cleaned[..<last].filter(\.isNumber)
        let fraction = String(cleaned[cleaned.index(after: last)...])
        guard fraction.allSatisfy(\.isNumber) else { return nil }

        let separatorCount = cleaned.filter { $0 == "." || $0 == "," }.count
        let isGroup = fraction.count == 3 && !(separatorCount == 1 && (whole.isEmpty || whole == "0"))
        if isGroup {
            return Decimal(string: whole + fraction, locale: posix)
        }
        guard fraction.count <= 3 else { return nil }
        let text = (whole.isEmpty ? "0" : whole) + "." + (fraction.isEmpty ? "0" : fraction)
        return Decimal(string: text, locale: posix).map(roundedToCents)
    }

    static func roundedToCents(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    private static let posix = Locale(identifier: "en_US_POSIX")
}
