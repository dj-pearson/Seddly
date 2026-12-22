import Foundation

/// The dispute timeline without AI. `AppServices.disputeSummary` asks the
/// server for a written one.
enum DisputeSummaryService {
    static func generateLocalSummary(entityName: String, commitments: [LocalCommitment]) -> String {
        func long(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }

        var text = String(localized: "Timeline of commitments from \(entityName)") + "\n\n"
        for commitment in commitments.sorted(by: { $0.createdAt < $1.createdAt }) {
            text += "\(long(commitment.screenshotDate ?? commitment.createdAt)): \(commitment.summary)"
            if let deadline = commitment.deadline { text += " (" + String(localized: "due \(long(deadline))") + ")" }
            if let amount = commitment.dollarAmount { text += ", \(amount.asDollars)" }
            let status = commitment.isOverdue ? CommitmentStatus.overdue : commitment.status
            text += "\n" + String(localized: "Source: \(commitment.source.label)")
            text += "\n" + String(localized: "Status: \(status.label)") + "\n\n"
        }
        let fulfilled = commitments.filter { $0.status == .fulfilled }.count
        let overdue = commitments.filter(\.isOverdue).count
        return text + String(localized: "\(fulfilled) of \(commitments.count) fulfilled, \(overdue) overdue.")
    }
}
