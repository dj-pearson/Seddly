import AppIntents
import Foundation
import SwiftData

// Siri and Shortcuts. These run in the app, so they use its store and the rest
// of the app sees every change. Those that read out or change the ledger need an
// unlocked device; adding to it doesn't.

struct AddCommitmentIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Commitment"
    static let description = IntentDescription("Adds a commitment to track in Seddly.")

    @Parameter(title: "Who made the commitment?")
    var entityName: String

    @Parameter(title: "What did they promise?")
    var summary: String

    @Parameter(title: "Deadline")
    var deadline: Date?

    @Parameter(title: "Dollar amount")
    var dollarAmount: Double?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let promise = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !promise.isEmpty else { throw $summary.needsValueError("What did they promise?") }

        let context = try SharedModelContainer.shared.get().mainContext
        // Siri may just have started the app, so the plan isn't known yet.
        let subscription = AppServices.shared.subscription
        await subscription.refresh()
        if let limit = subscription.currentTier.activeLimit {
            let active = try context.fetch(FetchDescriptor<LocalCommitment>()).filter { !$0.status.isFinished }.count
            guard active < limit else {
                return .result(dialog: "The Free plan tracks \(limit) active promises. Finish one or upgrade to add more.")
            }
        }
        let commitment = try CommitmentStore.shared.add(
            CommitmentDraft(
                entityName: entityName, summary: promise, fullText: promise, deadline: deadline,
                // Through text, because a Double can't hold most cent amounts.
                dollarAmount: dollarAmount.flatMap { Decimal(string: String($0)) }, source: .manual
            ),
            in: context
        )
        guard let due = commitment.deadline?.formatted(date: .abbreviated, time: .omitted) else {
            return .result(dialog: "Added: \(commitment.entityName), \(commitment.summary).")
        }
        return .result(dialog: "Added: \(commitment.entityName), \(commitment.summary), due \(due).")
    }
}

struct ViewOverdueIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Overdue Commitments"
    static let description = IntentDescription("Tells you how many commitments are overdue.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = try SharedModelContainer.shared.get().mainContext
        let overdue = CommitmentStore.openCommitments(in: context).filter(\.isOverdue)
        guard !overdue.isEmpty else { return .result(dialog: "Nothing is overdue.") }

        var names: [String] = []
        for name in overdue.map(\.entityName) where !names.contains(name) { names.append(name) }
        let list = Array(names.prefix(3)).formatted(.list(type: .and))
        guard names.count <= 3 else {
            return .result(dialog: "\(overdue.count) overdue, among others from \(list).")
        }
        return .result(dialog: "\(overdue.count) overdue, from \(list).")
    }
}

struct MarkFulfilledIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Commitment as Fulfilled"
    static let description = IntentDescription("Finds an open commitment by its text and marks it fulfilled.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Commitment text or name")
    var summaryText: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch try CommitmentSearch.find(summaryText) {
        case .failure(let problem):
            return .result(dialog: "\(problem.message)")
        case .success(let commitment):
            CommitmentStore.shared.setStatus(.fulfilled, for: commitment)
            return .result(dialog: "Marked as fulfilled: \(commitment.entityName), \(commitment.summary)")
        }
    }
}

struct UpdateDeadlineIntent: AppIntent {
    static let title: LocalizedStringResource = "Update Commitment Deadline"
    static let description = IntentDescription("Finds an open commitment by its text and changes its deadline.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Commitment text or name")
    var summaryText: String

    @Parameter(title: "New deadline")
    var newDeadline: Date

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch try CommitmentSearch.find(summaryText) {
        case .failure(let problem):
            return .result(dialog: "\(problem.message)")
        case .success(let commitment):
            CommitmentStore.shared.update(commitment) { $0.deadline = newDeadline }
            let date = newDeadline.formatted(date: .abbreviated, time: .omitted)
            return .result(dialog: "\(commitment.entityName), \(commitment.summary) is now due \(date).")
        }
    }
}

struct CheckEntityIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Accountability"
    static let description = IntentDescription("Tells you how many of their promises a person or company kept, from your records.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Person or company")
    var entityName: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = try SharedModelContainer.shared.get().mainContext
        let key = EntityMatcher.key(entityName)
        let entities = try context.fetch(FetchDescriptor<LocalEntity>())
        guard let entity = entities.first(where: { EntityMatcher.key($0.name) == key }) else {
            return .result(dialog: "Seddly has nothing saved from \(entityName).")
        }
        guard let explanation = entity.scoreExplanation else {
            return .result(dialog: "\(entity.name) has no score yet, because no commitment was kept or missed.")
        }
        return .result(dialog: "\(entity.name): \(explanation). \(entity.overdueCount) overdue.")
    }
}

/// Finds the one open commitment the user described.
@MainActor
private enum CommitmentSearch {
    struct Problem: Error {
        let message: String
    }

    static func find(_ text: String) throws -> Result<LocalCommitment, Problem> {
        let context = try SharedModelContainer.shared.get().mainContext
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = CommitmentStore.openCommitments(in: context).filter {
            $0.summary.localizedCaseInsensitiveContains(query) || $0.entityName.localizedCaseInsensitiveContains(query)
        }
        guard let first = matches.first else {
            return .failure(Problem(message: String(localized: "No open commitment matches \(query).")))
        }
        // Changing the wrong one would be worse than asking again.
        guard matches.count == 1 else {
            return .failure(Problem(message: String(localized: "Several open commitments match \(query). Use more of the text.")))
        }
        return .success(first)
    }
}

struct SeddlyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddCommitmentIntent(),
            phrases: [
                "Add a commitment in \(.applicationName)",
                "Track a promise in \(.applicationName)",
            ],
            shortTitle: "Add Commitment",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: ViewOverdueIntent(),
            phrases: [
                "Check overdue commitments in \(.applicationName)",
                "Show overdue in \(.applicationName)",
            ],
            shortTitle: "Check Overdue",
            systemImageName: "exclamationmark.circle"
        )
        AppShortcut(
            intent: MarkFulfilledIntent(),
            phrases: [
                "Mark commitment as fulfilled in \(.applicationName)",
                "Fulfill commitment in \(.applicationName)",
            ],
            shortTitle: "Mark Fulfilled",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: CheckEntityIntent(),
            phrases: [
                "Check accountability in \(.applicationName)",
                "How reliable is someone in \(.applicationName)",
            ],
            shortTitle: "Check Accountability",
            systemImageName: "person.circle"
        )
        AppShortcut(
            intent: UpdateDeadlineIntent(),
            phrases: [
                "Update commitment deadline in \(.applicationName)",
                "Change deadline in \(.applicationName)",
            ],
            shortTitle: "Update Deadline",
            systemImageName: "calendar.badge.clock"
        )
    }
}
