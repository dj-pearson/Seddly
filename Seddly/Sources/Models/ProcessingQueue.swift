import Foundation
import SwiftData

/// One screenshot or shared text on its way to becoming a commitment. The row
/// is also the record that a screenshot was seen, so it outlives processing.
@Model
final class ProcessingQueue {
    @Attribute(.unique) var id: UUID
    var screenshotAssetID: String
    var extractedText: String?
    var classifierResult: String?
    var ruleBasedScore: Int?
    var processingStatusRaw: String
    var createdAt: Date
    /// When the screenshot was taken. Relative dates are read against this.
    var screenshotDate: Date?
    var sourceRaw: String = "auto"
    /// The user agreed to send this item's text to the AI, or auto-analyse is
    /// on. Text is never sent without it.
    var isApprovedForAI: Bool = false
    /// Why the last attempt did not finish. A `ServiceFailure` raw value.
    var failureReasonRaw: String?
    var attemptCount: Int = 0
    /// Earliest automatic retry. Nil with a failure set means "wait for the
    /// user to tap Retry".
    var nextAttemptAt: Date?

    /// See `LocalCommitment.isAddedByExtension`.
    var isAddedByExtension: Bool = false

    var processingStatus: ProcessingStatus {
        get { ProcessingStatus(rawValue: processingStatusRaw) ?? .pending }
        set { processingStatusRaw = newValue.rawValue }
    }

    var source: CommitmentSource {
        get { CommitmentSource(rawValue: sourceRaw) ?? .auto }
        set { sourceRaw = newValue.rawValue }
    }

    var failure: ServiceFailure? {
        get { failureReasonRaw.flatMap(ServiceFailure.init(rawValue:)) }
        set { failureReasonRaw = newValue?.rawValue }
    }

    /// Stopped with a reason the user should see.
    var needsAttention: Bool { processingStatus == .pending && failure != nil }

    init(
        screenshotAssetID: String,
        extractedText: String? = nil,
        screenshotDate: Date? = nil,
        source: CommitmentSource = .auto,
        status: ProcessingStatus = .pending
    ) {
        self.id = UUID()
        self.screenshotAssetID = screenshotAssetID
        self.extractedText = extractedText
        self.screenshotDate = screenshotDate
        self.sourceRaw = source.rawValue
        self.processingStatusRaw = status.rawValue
        self.createdAt = .now
    }

    func recordFailure(_ failure: ServiceFailure, retryAfter: TimeInterval? = nil, now: Date = .now) {
        // Going offline or to the background says nothing about the item.
        if failure != .offline, failure != .cancelled { attemptCount += 1 }
        self.failure = failure
        processingStatus = .pending
        nextAttemptAt = RetryPolicy.nextRun(
            afterRuns: attemptCount, failure: failure, now: now, retryAfter: retryAfter
        )
    }

    func finish(_ status: ProcessingStatus) {
        processingStatus = status
        failure = nil
        nextAttemptAt = nil
    }

    /// Clears the reason so the item runs on the next pass.
    func requestRetry(now: Date = .now) {
        processingStatus = .pending
        failure = nil
        attemptCount = 0
        nextAttemptAt = now
    }

    enum ProcessingStatus: String, Codable, Sendable {
        /// Needs work: text recognition, triage or an AI call.
        case pending
        /// Text recognised; the user has to approve sending it to the AI.
        case awaitingReview
        case completed
        case skipped
    }
}
