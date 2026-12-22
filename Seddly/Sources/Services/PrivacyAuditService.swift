import Foundation
import SwiftData

/// The user's own log of what left the device. Every upload of their content
/// adds an entry, so for free users it stays empty.
enum PrivacyAuditService {
    static func recordAIExtraction(textLength: Int, destination: String, in context: ModelContext) {
        context.insert(PrivacyAuditEntry(
            eventType: .aiExtraction,
            destination: destination,
            dataSummary: String(localized: "\(textLength) characters of text from a screenshot"),
            textLengthSent: textLength
        ))
    }

    static func recordDisputeSummary(
        commitmentCount: Int, textLength: Int, destination: String, in context: ModelContext
    ) {
        context.insert(PrivacyAuditEntry(
            eventType: .disputeSummary,
            destination: destination,
            dataSummary: String(localized: "A timeline of \(commitmentCount) commitments"),
            textLengthSent: textLength
        ))
    }

    static func recordCloudSync(commitmentCount: Int, in context: ModelContext) {
        context.insert(PrivacyAuditEntry(
            eventType: .cloudSync,
            destination: String(localized: "your Seddly account"),
            dataSummary: String(localized: "\(commitmentCount) commitments"),
            textLengthSent: 0
        ))
    }

    /// The log as text, to share.
    static func report(on entries: [PrivacyAuditEntry], date: Date = .now) -> String {
        let now = date.formatted(date: .long, time: .shortened)
        let characters = entries.reduce(0) { $0 + $1.textLengthSent }
        var lines = [
            String(localized: "What Seddly sent from this device"),
            String(localized: "Generated \(now)"),
            "",
            String(localized: "Times: \(entries.count)"),
            String(localized: "Characters sent to the AI: \(characters)"),
        ]
        for entry in entries {
            lines += [
                "",
                entry.timestamp.formatted(date: .abbreviated, time: .shortened),
                "\(entry.eventType.label): \(entry.dataSummary)",
                String(localized: "To: \(entry.destination)"),
            ]
        }
        return lines.joined(separator: "\n")
    }
}
