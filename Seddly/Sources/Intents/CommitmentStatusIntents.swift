import AppIntents
import Foundation
import SwiftData

// The widget's buttons. Compiled into the app and the widget: conforming to
// `LiveActivityIntent` makes iOS run them in the app, which then also ends the
// Live Activity, updates the watch and starts a sync. Only the app writes.

struct FulfillCommitmentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark Fulfilled"
    static let description = IntentDescription("Marks this commitment as fulfilled.")
    static let isDiscoverable = false

    @Parameter(title: "Commitment ID")
    var commitmentID: String

    init() {}

    init(commitmentID: String) { self.commitmentID = commitmentID }

    @MainActor
    func perform() async throws -> some IntentResult {
        try CommitmentLookup.setStatus(.fulfilled, forID: commitmentID)
        return .result()
    }
}

struct DismissCommitmentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Dismiss Commitment"
    static let description = IntentDescription("Dismisses this commitment.")
    static let isDiscoverable = false

    @Parameter(title: "Commitment ID")
    var commitmentID: String

    init() {}

    init(commitmentID: String) { self.commitmentID = commitmentID }

    @MainActor
    func perform() async throws -> some IntentResult {
        try CommitmentLookup.setStatus(.dismissed, forID: commitmentID)
        return .result()
    }
}

@MainActor
private enum CommitmentLookup {
    static func setStatus(_ status: CommitmentStatus, forID rawID: String) throws {
        guard let id = UUID(uuidString: rawID) else { return }
        let context = try SharedModelContainer.shared.get().mainContext
        let descriptor = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == id })
        // Gone or changed since the widget was drawn: redraw it.
        guard let commitment = try context.fetch(descriptor).first, commitment.isOpen else {
            CommitmentStore.shared.publish(context, change: .derived)
            return
        }
        CommitmentStore.shared.setStatus(status, for: commitment)
    }
}
