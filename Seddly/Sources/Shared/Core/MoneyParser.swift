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
    ///
    /// Both ways to write a number are read everywhere, because people paste
    /// amounts. `locale` only decides the ambiguous ones: "1.250" is a
    /// thousand in Germany, and "1,250" is not a decimal in the US.
    static func parse(_ input: String, locale: Locale = .current) -> Decimal? {
        let stripped = westernDigits(input)
            .replacingOccurrences(of: "USD", with: "", options: .caseInsensitive)
            .filter { !$0.isWhitespace && !"$€£¥".contains($0) }
        guard !stripped.isEmpty,
              stripped.allSatisfy({ ($0.isASCII && $0.isNumber) || ".,'’".contains($0) }) else { return nil }
        guard let value = number(from: stripped, decimalSeparator: locale.decimalSeparator), value <= maximum else {
            return nil
        }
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
    /// three digits, which in money normally marks a group ("1,200", "1.200").
    /// A single `decimalSeparator` stays decimal, so that "1.200" typed in the
    /// US is not read as twelve hundred.
    private static func number(from token: String, decimalSeparator: String? = nil) -> Decimal? {
        let cleaned = token.filter { !"'’".contains($0) }
        guard let last = cleaned.lastIndex(where: { $0 == "." || $0 == "," }) else {
            return cleaned.isEmpty ? nil : Decimal(string: cleaned, locale: posix)
        }
        let whole = cleaned[..<last].filter(\.isNumber)
        let fraction = String(cleaned[cleaned.index(after: last)...])
        guard fraction.allSatisfy(\.isNumber) else { return nil }

        let separatorCount = cleaned.filter { $0 == "." || $0 == "," }.count
        let isDecimal = separatorCount == 1
            && (whole.isEmpty || whole == "0" || String(cleaned[last]) == decimalSeparator)
        let isGroup = fraction.count == 3 && !isDecimal
        if isGroup {
            return Decimal(string: whole + fraction, locale: posix)
        }
        guard fraction.count <= 3 else { return nil }
        let text = (whole.isEmpty ? "0" : whole) + "." + (fraction.isEmpty ? "0" : fraction)
        return Decimal(string: text, locale: posix).map(roundedToCents)
    }

    /// Arabic, Persian and Hindi keyboards type other digits and separators.
    private static func westernDigits(_ input: String) -> String {
        String(input.map { character in
            switch character {
            case "٫": return "."
            case "٬": return ","
            default:
                guard !character.isASCII, let digit = character.wholeNumberValue, 0 ... 9 ~= digit else { return character }
                return Character(String(digit))
            }
        })
    }

    static func roundedToCents(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    private static let posix = Locale(identifier: "en_US_POSIX")
}
