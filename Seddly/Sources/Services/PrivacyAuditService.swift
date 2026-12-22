import Foundation
import SwiftData

/// The user's own log of what left the device. Every upload adds an entry, so
/// for free users it stays empty.
enum PrivacyAuditService {
    static func recordAIExtraction(textLength: Int, destination: String, in context: ModelContext) {
        context.insert(PrivacyAuditEntry(
            eventType: .aiExtraction,
            destination: destination,
            dataSummary: "Sent \(textLength) characters of recognised text to find commitments",
            textLengthSent: textLength
        ))
    }

    static func recordDisputeSummary(
        commitmentCount: Int, textLength: Int, destination: String, in context: ModelContext
    ) {
        context.insert(PrivacyAuditEntry(
            eventType: .disputeSummary,
            destination: destination,
            dataSummary: "Sent a timeline of \(commitmentCount) commitment\(commitmentCount == 1 ? "" : "s") "
                + "for a dispute summary",
            textLengthSent: textLength
        ))
    }

    static func recordCloudSync(commitmentCount: Int, in context: ModelContext) {
        context.insert(PrivacyAuditEntry(
            eventType: .cloudSync,
            destination: "Your Seddly sync account",
            dataSummary: "Synced \(commitmentCount) commitment\(commitmentCount == 1 ? "" : "s")",
            textLengthSent: 0
        ))
    }

    static func generateReport(context: ModelContext) throws -> PrivacyAuditReport {
        let descriptor = FetchDescriptor<PrivacyAuditEntry>(
            sortBy: [SortDescriptor(\.timestamp, order: .reverse)]
        )
        let entries = try context.fetch(descriptor)

        let totalEvents = entries.count
        let totalCharsSent = entries.reduce(0) { $0 + $1.textLengthSent }

        var countsByType: [PrivacyAuditEntry.EventType: Int] = [:]
        for entry in entries {
            countsByType[entry.eventType, default: 0] += 1
        }

        let firstEvent = entries.last?.timestamp
        let lastEvent = entries.first?.timestamp

        return PrivacyAuditReport(
            totalEvents: totalEvents,
            totalCharactersSent: totalCharsSent,
            countsByType: countsByType,
            firstEventDate: firstEvent,
            lastEventDate: lastEvent,
            entries: entries
        )
    }

    static func exportReport(context: ModelContext) throws -> String {
        let report = try generateReport(context: context)
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .short

        var output = "SEDDLY PRIVACY AUDIT REPORT\n"
        output += "Generated: \(dateFormatter.string(from: .now))\n"
        output += String(repeating: "=", count: 40) + "\n\n"

        output += "SUMMARY\n"
        output += "Total data transmissions: \(report.totalEvents)\n"
        output += "Total characters sent off-device: \(report.totalCharactersSent)\n"

        if let first = report.firstEventDate {
            output += "First transmission: \(dateFormatter.string(from: first))\n"
        }
        if let last = report.lastEventDate {
            output += "Most recent: \(dateFormatter.string(from: last))\n"
        }

        output += "\nBREAKDOWN BY TYPE\n"
        for type in PrivacyAuditEntry.EventType.allCases {
            let count = report.countsByType[type] ?? 0
            output += "  \(type.label): \(count)\n"
        }

        output += "\nDETAILED LOG\n"
        output += String(repeating: "-", count: 40) + "\n"
        for entry in report.entries {
            output += "\(dateFormatter.string(from: entry.timestamp))\n"
            output += "  Type: \(entry.eventType.label)\n"
            output += "  Destination: \(entry.destination)\n"
            output += "  Detail: \(entry.dataSummary)\n\n"
        }

        return output
    }
}

struct PrivacyAuditReport {
    let totalEvents: Int
    let totalCharactersSent: Int
    let countsByType: [PrivacyAuditEntry.EventType: Int]
    let firstEventDate: Date?
    let lastEventDate: Date?
    let entries: [PrivacyAuditEntry]
}
