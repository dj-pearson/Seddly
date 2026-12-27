import Observation
import SwiftData
import SwiftUI

/// The screens that can be opened from the ledger and from each other.
enum LedgerRoute: Hashable {
    case commitment(LocalCommitment)
    case person(LocalEntity)
    case letter(LocalEntity)
}

struct LedgerDestination: View {
    let route: LedgerRoute

    var body: some View {
        switch route {
        case .commitment(let commitment): CommitmentDetailView(commitment: commitment)
        case .person(let entity): EntityProfileView(entity: entity)
        case .letter(let entity): EscalationLetterView(entity: entity)
        }
    }
}

/// What is open on top of the ledger. One value, so two sheets can never
/// compete, and iPhone and iPad behave the same.
@MainActor
@Observable
final class LedgerFlow {
    enum Sheet: Identifiable {
        case add
        case filter
        case plans
        case reviewQueue
        case backfill
        case bulkEdit
        case approveText(ProcessingQueue)

        var id: String {
            switch self {
            case .add: "add"
            case .filter: "filter"
            case .plans: "plans"
            case .reviewQueue: "reviewQueue"
            case .backfill: "backfill"
            case .bulkEdit: "bulkEdit"
            case .approveText(let item): "approveText-\(item.id)"
            }
        }
    }

    var sheet: Sheet?
    var snoozing: LocalCommitment?
    var errorMessage: String?
    /// What is open. iPad lists the first in the detail column and stacks the
    /// rest there, so rotating or resizing keeps the place.
    var path: [LedgerRoute] = []

    /// Leaves the screens of something that was deleted.
    func close(_ route: LedgerRoute) {
        if let index = path.firstIndex(of: route) { path.removeSubrange(index...) }
    }

    /// Opens the form, or the plans if the free plan is full.
    func add(activeCount: Int, limit: Int?) {
        if let limit, activeCount >= limit {
            sheet = .plans
        } else {
            sheet = .add
        }
    }
}

/// The sheets, dialogs and link handling of the ledger.
struct LedgerPresentation: ViewModifier {
    @Bindable var flow: LedgerFlow
    @Bindable var viewModel: LedgerViewModel
    let visible: [LocalCommitment]
    @Environment(\.modelContext) private var modelContext
    @Environment(AppServices.self) private var services

    func body(content: Content) -> some View {
        handlers(dialogs(content.sheet(item: $flow.sheet, content: sheet)))
            .environment(flow)
    }

    @ViewBuilder
    private func sheet(_ sheet: LedgerFlow.Sheet) -> some View {
        switch sheet {
        case .add: ManualEntryView()
        case .filter: FilterView(viewModel: viewModel)
        case .plans: SubscriptionSheet()
        case .reviewQueue: ReviewQueueView()
        case .backfill: BackfillSheet()
        case .bulkEdit: BulkEditView(viewModel: viewModel, commitments: viewModel.selected(in: visible))
        case .approveText(let item):
            AITextReviewView(text: item.extractedText ?? "") { finishReview(of: item, approvedText: $0) }
        }
    }

    /// - Parameter approvedText: what may be sent, or nil to keep it here.
    private func finishReview(of item: ProcessingQueue, approvedText: String?) {
        flow.sheet = nil
        do {
            if let approvedText {
                try services.processing.approve(item, text: approvedText, in: modelContext)
                Task { await services.processQueue() }
            } else {
                try services.processing.keepOnDevice(item, in: modelContext)
            }
        } catch {
            flow.errorMessage = String(localized: "Your choice wasn't saved: \(error.localizedDescription) Try again.")
        }
    }

    private func dialogs(_ view: some View) -> some View {
        view
            .confirmationDialog(
                "Snooze",
                isPresented: Binding(read: { flow.snoozing != nil }, write: { if !$0 { flow.snoozing = nil } }),
                titleVisibility: .visible,
                presenting: flow.snoozing
            ) { commitment in
                ForEach([1, 3, 7], id: \.self) { days in
                    Button("\(days) days") {
                        viewModel.snooze(commitment, days: days)
                        HapticsService.tap()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { commitment in
                Text("Hides “\(commitment.summary)” from the ledger for a while. The deadline and its reminders stay as they are.")
            }
            .alert("Something went wrong", isPresented: Binding(
                read: { flow.errorMessage != nil }, write: { if !$0 { flow.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(flow.errorMessage ?? "")
            }
    }

    private func handlers(_ view: some View) -> some View {
        view
            .onChange(of: services.links.commitment, initial: true) { _, target in
                guard let target else { return }
                flow.sheet = nil
                flow.path = [.commitment(target)]
                services.links.commitment = nil
            }
            .onChange(of: services.links.showsReviewQueue, initial: true) { _, isRequested in
                guard isRequested else { return }
                flow.sheet = .reviewQueue
                services.links.showsReviewQueue = false
            }
            .onChange(of: services.links.showsSubscription, initial: true) { _, isRequested in
                guard isRequested else { return }
                flow.sheet = .plans
                services.links.showsSubscription = false
            }
            .task(id: services.foundCount) {
                guard services.foundCount > 0 else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { SeddlyMotion.run { services.clearFoundCount() } }
            }
    }
}

struct SubscriptionSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SubscriptionView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}

private struct BackfillSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BackfillView { dismiss() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
    }
}

/// Status and category for everything that is selected.
private struct BulkEditView: View {
    let viewModel: LedgerViewModel
    let commitments: [LocalCommitment]
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Set status") {
                    ForEach(CommitmentStatus.choices) { status in
                        Button {
                            apply { try viewModel.setStatus(status, for: commitments) }
                        } label: {
                            Label(status.label, systemImage: status.icon)
                        }
                    }
                }
                Section("Set category") {
                    ForEach(CommitmentCategory.allCases) { category in
                        Button {
                            apply { viewModel.bulkUpdateCategory(category, in: commitments) }
                        } label: {
                            Label(category.label, systemImage: category.icon)
                        }
                    }
                }
            }
            .foregroundStyle(.primary)
            .navigationTitle("Edit \(commitments.count) items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .alert("Not saved", isPresented: Binding(read: { problem != nil }, write: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func apply(_ change: () throws -> Void) {
        do {
            try viewModel.performUndoably(
                String(localized: "Changed \(commitments.count) items"), on: commitments, change: change
            )
        } catch {
            problem = error.localizedDescription
            return
        }
        viewModel.clearSelection()
        dismiss()
    }
}
