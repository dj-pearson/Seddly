import Foundation
import Observation
import SwiftData

/// Turns opened links into something the ledger shows, on iPhone and iPad.
@MainActor
@Observable
final class DeepLinkRouter {
    /// Commitment to show. The visible ledger navigates to it and sets it to nil.
    var commitment: LocalCommitment?
    var showsReviewQueue = false
    var showsSubscription = false
    /// True until a ledger has taken over the link.
    var isPending: Bool { commitment != nil || showsReviewQueue || showsSubscription }

    /// Set when a link can't be followed. The root view shows it.
    var problem: String?

    func open(_ url: URL, in context: ModelContext) {
        guard let link = DeepLink(url: url) else {
            problem = String(localized: "Seddly can't open this link. It may be incomplete.")
            return
        }
        switch link {
        case .ledger: break
        case .reviewQueue: showsReviewQueue = true
        case .subscription: showsSubscription = true
        case .commitment, .commitmentPrefix: find(link, in: context)
        }
    }

    private func find(_ link: DeepLink, in context: ModelContext) {
        do {
            if case .commitment(let id) = link {
                let descriptor = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == id })
                commitment = try context.fetch(descriptor).first
            } else {
                commitment = try context.fetch(FetchDescriptor<LocalCommitment>()).first { link.matches($0.id) }
            }
            if commitment == nil {
                problem = String(
                    localized: "This commitment isn't on this device. It may have been deleted, or it was saved on a device that doesn't sync with this one."
                )
            }
        } catch {
            problem = String(localized: "Seddly couldn't read its data: \(error.localizedDescription) Try the link again.")
        }
    }
}
