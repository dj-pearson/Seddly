import Foundation

struct ParsedCommitment: Equatable, Sendable {
    var summary: String
    /// Nil when the text gives no usable name. Callers show "Unknown sender"
    /// and send the item to review rather than inventing one.
    var counterparty: String?
    var deadline: Date?
    var amount: MoneyAmount?
    var phone: String?
    var type: CommitmentType
    /// Rule score, 0-100.
    var score: Int

    /// Same 0-10 scale the AI uses.
    var confidence: Int { max(1, min(10, Int((Double(score) / 10).rounded()))) }

    /// The ledger's amount column is US dollars, so other currencies are not
    /// silently relabelled.
    var dollarAmount: Decimal? {
        guard let amount, amount.currencyCode == "USD" else { return nil }
        return amount.value
    }

    var explanation: String {
        var parts = [String(localized: "promise language")]
        if deadline != nil { parts.append(String(localized: "a date")) }
        if amount != nil { parts.append(String(localized: "an amount")) }
        let list = parts.formatted(.list(type: .and))
        return String(localized: "Found \(list) on this device. No text was sent anywhere.")
    }
}

/// Turns recognised text into a commitment without any network call. Used by
/// the free tier, offline mode, backfill and the Share Extension.
enum OnDeviceParser {
    static let unknownCounterparty = "Unknown sender"
    static let summaryLimit = 200

    static func parse(
        _ text: String,
        capturedAt reference: Date,
        calendar: Calendar = .current,
        dayFirst: Bool? = nil
    ) -> ParsedCommitment? {
        let allLines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let lines = allLines.filter { !isInterfaceNoise($0) }
        guard !lines.isEmpty else { return nil }

        let sentences = sentences(in: lines)
        guard let best = sentences.enumerated().max(by: { a, b in
            let scoreA = RuleFilterService.score(text: a.element)
            let scoreB = RuleFilterService.score(text: b.element)
            // On a tie the earlier sentence wins.
            return scoreA != scoreB ? scoreA < scoreB : a.offset > b.offset
        }) else { return nil }

        let body = lines.joined(separator: "\n")
        let dates = DeadlineParser(reference: reference, calendar: calendar, dayFirst: dayFirst)
        let score = RuleFilterService.score(text: body)

        return ParsedCommitment(
            summary: summary(from: best.element),
            counterparty: counterparty(in: lines),
            deadline: dates.deadline(in: best.element) ?? nearby(best.offset, sentences, dates.deadline(in:)),
            amount: MoneyParser.firstAmount(in: best.element)
                ?? nearby(best.offset, sentences, MoneyParser.firstAmount(in:)),
            phone: phone(in: body),
            type: RuleFilterService.isHedged(best.element) ? .softCommitment : .firmPromise,
            score: score
        )
    }

    // MARK: - Sentences

    private static func sentences(in lines: [String]) -> [String] {
        // OCR breaks one sentence over several lines; rejoin before splitting.
        var paragraphs: [String] = []
        for line in lines {
            if let last = paragraphs.last, let end = last.last, !".!?:".contains(end),
               let first = line.first, first.isLowercase || first.isNumber || first == "$" {
                paragraphs[paragraphs.count - 1] = last + " " + line
            } else {
                paragraphs.append(line)
            }
        }
        return paragraphs.flatMap { paragraph -> [String] in
            var pieces: [String] = []
            var start = paragraph.startIndex
            for match in paragraph.matches(of: /[.!?]+\s+(?=[A-Z"'“])/) {
                let piece = paragraph[start..<match.range.upperBound].trimmingCharacters(in: .whitespaces)
                // Keep "Mr. Lee", "Dr. Ortiz" and "St. James" in one piece.
                if piece.contains(/\b(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|No|Inc|Co)\.$/) { continue }
                pieces.append(piece)
                start = match.range.upperBound
            }
            pieces.append(paragraph[start...].trimmingCharacters(in: .whitespaces))
            return pieces.filter { !$0.isEmpty }
        }
    }

    private static func nearby<T>(_ index: Int, _ sentences: [String], _ read: (String) -> T?) -> T? {
        let order = sentences.indices.sorted { abs($0 - index) < abs($1 - index) }
        for candidate in order where candidate != index {
            if let value = read(sentences[candidate]) { return value }
        }
        return nil
    }

    private static func summary(from sentence: String) -> String {
        guard sentence.count > summaryLimit else { return sentence }
        let cut = sentence.prefix(summaryLimit - 1)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end] + "…"
    }

    // MARK: - Screen furniture

    static func isInterfaceNoise(_ line: String) -> Bool {
        let lower = line.lowercased()
        let exact: Set<String> = [
            "imessage", "text message", "sms", "rcs", "delivered", "read", "sent", "edit", "back", "cancel", "done",
            "reply", "reply all", "forward", "inbox", "search", "send", "today", "yesterday", "active now", "online",
            "message", "messages", "type a message", "details", "info", "lte", "5g", "4g", "wi-fi", "unknown sender",
            "report junk", "add to contacts",
        ]
        if exact.contains(lower) { return true }
        // Clock, battery, signal and unread counts.
        if lower.wholeMatch(of: /[‹<>›\s]*[0-9]{1,3}\s*%?[‹<>›\s]*/) != nil { return true }
        if lower.wholeMatch(of: /[0-9]{1,2}[:.][0-9]{2}\s*(?:am|pm)?(?:\s+(?:5g|4g|lte|[0-9]{1,3}\s*%?|\W+))*/) != nil { return true }
        // Message timestamps: "Today 9:41 AM", "Mon, Mar 3 at 9:41 AM", "Read 9:42 AM".
        let stamp = #/
            (?:today|yesterday|read|delivered|sent|(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*)?,?\s*
            (?:[a-z]{3,9}\.?\s+[0-9]{1,2}(?:,?\s+[0-9]{4})?|[0-9]{1,2}\/[0-9]{1,2}(?:\/[0-9]{2,4})?)?,?\s*
            (?:at\s+)?[0-9]{1,2}:[0-9]{2}\s*(?:am|pm)?
        /#
        return lower.wholeMatch(of: stamp) != nil
    }

    // MARK: - Counterparty

    static func counterparty(in lines: [String]) -> String? {
        // An explicit sender beats position on screen.
        for line in lines.prefix(12) {
            if let match = line.firstMatch(of: /(?i)^from:\s*"?([^"<\[(]+?)"?\s*(?:[<\[(].*)?$/),
               let name = cleanName(String(match.output.1), relaxed: true) {
                return name
            }
        }
        // Header of a chat or email: the first short name-like line.
        for line in lines.prefix(4) {
            if let name = cleanName(line, relaxed: false) { return name }
        }
        // SMS style: "Acme Plumbing: your appointment is confirmed".
        for line in lines.prefix(6) {
            if let match = line.firstMatch(of: /^([A-Z][A-Za-z0-9&'’. ]{1,38}):\s+\S/),
               let name = cleanName(String(match.output.1), relaxed: false) {
                return name
            }
        }
        // Email sign-off.
        for (index, line) in lines.enumerated() {
            if let match = line.firstMatch(of: /(?i)^(?:thanks|thank you|regards|best|best regards|kind regards|sincerely|cheers)[,!.]*(?:\s+(.+))?$/) {
                let inline = match.output.1.map(String.init)
                let following = index + 1 < lines.count ? lines[index + 1] : nil
                if let name = (inline ?? following).flatMap({ cleanName($0, relaxed: false) }) { return name }
            }
        }
        // "This is Maria from Acme", "Dana here".
        let body = lines.joined(separator: " ")
        if let match = body.firstMatch(of: /\b[Tt]his is ([A-Z][a-z'’]+(?:\s[A-Z][a-z'’]+)?(?: (?:from|with|at) [A-Z][A-Za-z&'’]+(?:\s[A-Z][A-Za-z&'’]+){0,2})?)/) {
            return String(match.output.1)
        }
        // A chat whose header is only a number.
        for line in lines.prefix(4) where phone(in: line) != nil && line.filter(\.isLetter).isEmpty {
            return line.trimmingCharacters(in: CharacterSet(charactersIn: "‹<>› "))
        }
        return nil
    }

    private static func cleanName(_ raw: String, relaxed: Bool) -> String? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "‹<>›«»•·|*- \t,"))
        guard (2...40).contains(trimmed.count),
              trimmed.contains(where: \.isLetter),
              !trimmed.contains(where: { "?!:;=@/$".contains($0) }) else { return nil }
        let words = trimmed.split(separator: " ")
        guard (1...5).contains(words.count) else { return nil }
        if relaxed { return trimmed }

        // A trailing full stop means a sentence, except in "Acme Inc." or "Priya S."
        if trimmed.hasSuffix("."), !trimmed.contains(/(?:\s[A-Z]|Inc|Co|Ltd|Jr|Sr)\.$/) { return nil }
        let connectors: Set<String> = ["of", "and", "the", "&", "de", "la", "van", "von", "from", "at", "for"]
        let looksNamed = words.allSatisfy { word in
            connectors.contains(String(word)) || word.first.map { $0.isUppercase || $0.isNumber } == true
        }
        guard looksNamed, trimmed.first?.isLetter == true else { return nil }

        let notNames: Set<String> = [
            "hi", "hey", "hello", "ok", "okay", "yes", "no", "sure", "thanks", "thank", "great", "perfect", "sorry",
            "please", "will", "we'll", "i'll", "i", "we", "you", "your", "re", "fwd", "subject", "to", "cc", "date",
            "invoice", "order", "receipt", "confirmation", "settings", "notifications", "home", "menu", "chats",
            "calls", "status", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "total",
            "got", "sounds", "deal", "it's", "that's", "the", "this", "can", "just", "guaranteed", "promise",
        ]
        guard let first = words.first?.lowercased().replacingOccurrences(of: "’", with: "'"),
              !notNames.contains(first.trimmingCharacters(in: CharacterSet(charactersIn: ",."))) else { return nil }
        return trimmed
    }

    // MARK: - Phone

    static func phone(in text: String) -> String? {
        let pattern = /(?:^|[^0-9$.\/-])(\+?[0-9]{1,3}[\s.-]?)?(\([0-9]{3}\)\s?|[0-9]{3}[\s.-])([0-9]{3}[\s.-][0-9]{4})(?![0-9])/
        guard let match = text.firstMatch(of: pattern) else { return nil }
        let prefix = match.output.1.map(String.init) ?? ""
        return (prefix + match.output.2 + match.output.3).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
