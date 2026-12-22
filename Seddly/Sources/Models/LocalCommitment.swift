import Foundation
import SwiftData

@Model
final class LocalCommitment {
    @Attribute(.unique) var id: UUID
    var entityName: String
    var summary: String
    var fullText: String
    var deadline: Date?
    var dollarAmount: Decimal?
    var statusRaw: String
    var confidenceScore: Int
    var aiReasoning: String?
    var sourceRaw: String
    var commitmentTypeRaw: String?
    var screenshotAssetID: String?
    var screenshotDate: Date?
    var notes: String?
    /// True while the item waits in the review queue for the user to confirm it.
    var needsAIProcessing: Bool
    /// In the review queue only because the Free plan had no slot for it.
    var isHeldByPlan: Bool = false
    var categoryRaw: String?
    var calendarEventID: String?
    /// `updatedAt` when the calendar event was last written.
    var calendarEventVersion: Date?
    /// The event was removed because this was finished. Reopening restores it.
    var returnsToCalendar: Bool = false
    var customStatusLabel: String?
    var workflowID: UUID?
    var createdAt: Date
    var updatedAt: Date
    /// Hides the commitment from the active ledger until this date passes. The
    /// deadline is untouched, so urgency and reminders keep the real date.
    var snoozedUntil: Date?
    /// Phone number seen next to the promise. Kept on this device only.
    var counterpartyPhone: String?
    /// True while this row differs from the server. New rows start dirty, so
    /// the first sync after subscribing uploads everything.
    var isDirty: Bool = true
    /// Server `updated_at` of the version last exchanged. Nil if never synced.
    var lastSyncedAt: Date?
    /// Why the server refused this row, if it did. A `ServiceFailure` raw value.
    var syncFailureRaw: String?

    /// Set by the Share Extension. The app's store doesn't notice changes made by
    /// another process, so it picks these up when it becomes active.
    var isAddedByExtension: Bool = false

    /// Not `entity`: Core Data doesn't allow a property with the name of an
    /// `NSManagedObject` member.
    @Relationship(inverse: \LocalEntity.commitments)
    var person: LocalEntity?

    var status: CommitmentStatus {
        get { CommitmentStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var source: CommitmentSource {
        get { CommitmentSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var commitmentType: CommitmentType? {
        get { commitmentTypeRaw.flatMap { CommitmentType(rawValue: $0) } }
        set { commitmentTypeRaw = newValue?.rawValue }
    }

    var syncStatus: SyncStatus {
        guard lastSyncedAt != nil else { return .local }
        return isDirty ? .pendingSync : .synced
    }

    var category: CommitmentCategory {
        get { CommitmentCategory(rawValue: categoryRaw ?? "") ?? .uncategorized }
        set { categoryRaw = newValue.rawValue }
    }

    /// Still waiting on the other party. Includes overdue items.
    var isOpen: Bool { status.isOpen }

    /// Counts towards the Free plan's limit.
    var isActive: Bool { PlanLimit.isActive(status: status, needsReview: needsAIProcessing) }

    /// Remembers the event of this commitment, or that it has none.
    func linkCalendarEvent(_ identifier: String?) {
        calendarEventID = identifier
        calendarEventVersion = identifier == nil ? nil : updatedAt
        returnsToCalendar = false
    }

    var isOverdue: Bool { DeadlineRules.isOverdue(status: status, deadline: deadline) }

    var urgencyLevel: UrgencyLevel { DeadlineRules.urgency(status: status, deadline: deadline) }

    /// True while hidden from the active ledger. Callers should use this instead of reading
    /// `snoozedUntil` directly so the "date has passed" case is handled.
    var isSnoozed: Bool {
        guard let snoozedUntil else { return false }
        return snoozedUntil > .now
    }

    init(
        entityName: String,
        summary: String,
        fullText: String,
        deadline: Date? = nil,
        dollarAmount: Decimal? = nil,
        status: CommitmentStatus = .pending,
        confidenceScore: Int = 0,
        aiReasoning: String? = nil,
        source: CommitmentSource = .manual,
        commitmentType: CommitmentType? = nil,
        screenshotAssetID: String? = nil,
        screenshotDate: Date? = nil,
        notes: String? = nil,
        needsAIProcessing: Bool = false,
        id: UUID = UUID()
    ) {
        self.id = id
        self.entityName = entityName
        self.summary = summary
        self.fullText = fullText
        self.deadline = deadline
        self.dollarAmount = dollarAmount
        self.statusRaw = status.rawValue
        self.confidenceScore = confidenceScore
        self.aiReasoning = aiReasoning
        self.sourceRaw = source.rawValue
        self.commitmentTypeRaw = commitmentType?.rawValue
        self.screenshotAssetID = screenshotAssetID
        self.screenshotDate = screenshotDate
        self.notes = notes
        self.needsAIProcessing = needsAIProcessing
        self.createdAt = .now
        self.updatedAt = .now
    }
}
