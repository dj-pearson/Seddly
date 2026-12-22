import Foundation

/// The Free plan's limit on active commitments. The same rules as Android:
/// what is found or shared is always kept, but without a free slot it waits in
/// the review queue. Adding, keeping and reopening need a slot.
enum PlanLimit {
    /// - Parameter limit: nil for plans without a limit.
    static func hasRoom(active: Int, adding: Int = 1, limit: Int?) -> Bool {
        guard let limit, adding > 0 else { return true }
        return active + adding <= limit
    }

    /// Items waiting for review are not active yet.
    static func isActive(status: CommitmentStatus, needsReview: Bool) -> Bool {
        !status.isFinished && !needsReview
    }

    struct Reached: LocalizedError, Equatable {
        var limit: Int

        var errorDescription: String? {
            String(localized: "The Free plan tracks \(limit) active promises. Finish one or upgrade to add more.")
        }
    }
}
