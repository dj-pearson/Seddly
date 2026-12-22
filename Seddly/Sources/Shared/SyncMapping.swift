import Foundation
import SwiftData

extension CommitmentRecord {
    /// Main-actor or context-actor only, like the model it reads.
    init(_ model: LocalCommitment) {
        self.init(
            id: model.id,
            entityName: model.entityName,
            summary: model.summary,
            fullText: model.fullText,
            deadline: model.deadline,
            dollarAmount: model.dollarAmount,
            status: model.status,
            confidence: model.confidenceScore,
            aiReasoning: model.aiReasoning,
            source: model.source,
            category: model.category,
            screenshotDate: model.screenshotDate,
            notes: model.notes,
            customStatusLabel: model.customStatusLabel,
            createdAt: model.createdAt,
            deletedAt: nil,
            updatedAt: nil
        )
    }

    /// Writes the server's version over a local row. Device-only fields
    /// (screenshot, phone, snooze, calendar event, review flag) are kept.
    func apply(to model: LocalCommitment, serverUpdatedAt: Date) {
        model.entityName = entityName
        model.summary = summary
        model.fullText = fullText
        model.deadline = deadline
        model.dollarAmount = dollarAmount
        model.status = DeadlineRules.reconciledStatus(status: status, deadline: deadline)
        model.confidenceScore = confidence
        model.aiReasoning = aiReasoning
        model.source = source
        model.category = category
        model.screenshotDate = screenshotDate
        model.notes = notes
        model.customStatusLabel = customStatusLabel
        model.createdAt = createdAt
        model.updatedAt = serverUpdatedAt
        model.lastSyncedAt = serverUpdatedAt
        model.isDirty = false
        model.syncFailureRaw = nil
    }
}

extension EntityRecord {
    init(_ model: LocalEntity) {
        self.init(id: model.id, name: model.name, createdAt: model.createdAt, deletedAt: nil, updatedAt: nil)
    }
}
