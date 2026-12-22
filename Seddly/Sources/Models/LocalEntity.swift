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

    var score: AccountabilityScore {
        AccountabilityScore(fulfilled: fulfilledCount, overdue: overdueCount)
    }

    /// Nil until at least one commitment was kept or missed.
    var scoreExplanation: String? {
        guard score.rate != nil else { return nil }
        return String(localized: "\(score.fulfilled) of \(score.resolved) finished or missed commitments were fulfilled")
    }

    /// Says whose records these are, because the reader may take the numbers for
    /// an independent rating.
    var shareableScoreCard: String {
        [
            String(localized: "\(name): my records in Seddly"),
            String(localized: "\(totalCommitments) commitments"),
            scoreExplanation ?? String(localized: "None was fulfilled or missed yet"),
            String(localized: "\(overdueCount) overdue"),
        ].joined(separator: "\n")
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
