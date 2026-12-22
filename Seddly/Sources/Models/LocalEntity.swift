import Foundation
import SwiftData

@Model
final class LocalEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    /// See `LocalCommitment.isDirty`.
    var isDirty: Bool = true
    var lastSyncedAt: Date?

    @Relationship(deleteRule: .nullify)
    var commitments: [LocalCommitment]

    var totalCommitments: Int {
        commitments.count
    }

    var fulfilledCount: Int {
        commitments.filter { $0.status == .fulfilled }.count
    }

    var overdueCount: Int {
        commitments.filter(\.isOverdue).count
    }

    var fulfillmentRate: Double {
        guard totalCommitments > 0 else { return 0 }
        return Double(fulfilledCount) / Double(totalCommitments)
    }

    var score: AccountabilityScore {
        AccountabilityScore(fulfilled: fulfilledCount, overdue: overdueCount)
    }

    /// 0-100, or nil until at least one commitment was kept or missed.
    var accountabilityScore: Int? { score.value }

    var accountabilityGrade: String? { score.grade }

    var shareableScoreCard: String {
        var lines: [String] = []
        if let value = accountabilityScore, let grade = accountabilityGrade {
            lines.append("\(name) — Accountability Score: \(value)/100 (Grade: \(grade))")
        } else {
            lines.append("\(name) — No score yet: no commitment has been kept or missed")
        }
        lines.append("Fulfilled \(fulfilledCount) of \(totalCommitments) tracked commitment\(totalCommitments == 1 ? "" : "s").")
        lines.append("\(overdueCount) overdue.")
        lines.append("— Tracked by Seddly (seddly.com)")
        return lines.joined(separator: "\n")
    }

    /// Open commitments, most urgent first. Includes overdue ones.
    var openCommitments: [LocalCommitment] {
        commitments
            .filter(\.isOpen)
            .sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }
    }

    init(name: String, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.createdAt = .now
        self.updatedAt = .now
        self.commitments = []
    }
}
