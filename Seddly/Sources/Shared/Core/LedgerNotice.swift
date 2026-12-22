import Foundation

/// The ledger shows one notice at a time. This decides which.
enum LedgerNotice: Equatable, Sendable {
    /// Screenshots are being read.
    case processing
    /// Texts wait for the user's permission to be sent to the AI.
    case approveTexts(Int)
    /// Unclear or unfinished items wait in the review queue.
    case review(Int)
    /// The last pass added commitments.
    case found(Int)
    case offline
    /// The free plan accepts no more active commitments.
    case freeLimit(active: Int)

    struct Inputs: Equatable, Sendable {
        var isProcessing = false
        var textsToApprove = 0
        var itemsToReview = 0
        var found = 0
        /// Only true if the user has online features to miss.
        var isMissingConnection = false
        var activeCount = 0
        var activeLimit: Int?
    }

    /// Work in progress first, then what waits for the user, then information.
    static func current(_ inputs: Inputs) -> LedgerNotice? {
        if inputs.isProcessing { return .processing }
        if inputs.textsToApprove > 0 { return .approveTexts(inputs.textsToApprove) }
        if inputs.itemsToReview > 0 { return .review(inputs.itemsToReview) }
        if inputs.found > 0 { return .found(inputs.found) }
        if inputs.isMissingConnection { return .offline }
        if let limit = inputs.activeLimit, inputs.activeCount >= limit { return .freeLimit(active: inputs.activeCount) }
        return nil
    }
}
