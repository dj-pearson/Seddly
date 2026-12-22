import SwiftUI
import SwiftData

struct ReviewQueueView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services
    /// Items that stopped with a reason. They stay until the user decides.
    @Query(
        filter: #Predicate<ProcessingQueue> { $0.processingStatusRaw == "pending" && $0.failureReasonRaw != nil },
        sort: \ProcessingQueue.createdAt,
        order: .reverse
    )
    private var stoppedItems: [ProcessingQueue]
    @State private var errorMessage: String?
    @Query(
        filter: #Predicate<LocalCommitment> { $0.needsAIProcessing == true },
        sort: \LocalCommitment.createdAt,
        order: .reverse
    )
    private var pendingReview: [LocalCommitment]
    @State private var searchText = ""

    private var filteredReview: [LocalCommitment] {
        guard !searchText.isEmpty else { return pendingReview }
        return pendingReview.filter {
            $0.entityName.localizedCaseInsensitiveContains(searchText) ||
            $0.summary.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if searchText.isEmpty, !stoppedItems.isEmpty { stoppedSection }
                if !filteredReview.isEmpty { reviewSection }
            }
            .overlay {
                if pendingReview.isEmpty, stoppedItems.isEmpty {
                    ContentUnavailableView(
                        "All caught up", systemImage: "checkmark.circle", description: Text("Nothing needs your review.")
                    )
                } else if filteredReview.isEmpty, !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Name or promise")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("review.done")
                }
            }
            .alert("Not saved", isPresented: Binding(
                read: { errorMessage != nil }, write: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Unclear commitments

    private var reviewSection: some View {
        Section {
            ForEach(filteredReview) { commitment in
                VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                    Text(commitment.entityName)
                        .font(.subheadline.weight(.semibold))
                    Text(commitment.summary)
                    ConfidenceBadgeView(score: commitment.confidenceScore)
                    if let reasoning = commitment.aiReasoning {
                        Text(reasoning)
                            .font(.footnote)
                            .foregroundStyle(SeddlyColors.muted)
                    }
                    actionRow {
                        Button("Keep") { keep(commitment) }
                            .buttonStyle(.seddlyPrimary)
                            .accessibilityIdentifier("review.keep")
                        Button("Dismiss") { dismissItem(commitment) }
                            .buttonStyle(.seddlySecondary)
                            .accessibilityIdentifier("review.dismiss")
                    }
                }
                .padding(.vertical, SeddlySpacing.xs)
            }
        } header: {
            Text("Is this a commitment?")
        } footer: {
            Text("Seddly isn't sure about these. Keep the real ones.")
        }
    }

    private func keep(_ commitment: LocalCommitment) {
        services.store.update(commitment) { $0.needsAIProcessing = false }
        ClassifierFeedbackService.recordAutoDetection()
    }

    private func dismissItem(_ commitment: LocalCommitment) {
        services.store.update(commitment) {
            $0.status = .dismissed
            $0.needsAIProcessing = false
        }
        ClassifierFeedbackService.recordDismissal()
    }

    /// Side by side, or stacked when the text is too large for that.
    private func actionRow(@ViewBuilder _ buttons: () -> some View) -> some View {
        let buttons = buttons()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: SeddlySpacing.md) { buttons }
            VStack(spacing: SeddlySpacing.md) { buttons }
        }
    }

    // MARK: - Screenshots that stopped

    private var stoppedSection: some View {
        Section("Not finished") {
            ForEach(stoppedItems) { item in
                VStack(alignment: .leading, spacing: SeddlySpacing.md) {
                    Label(item.failure?.title ?? String(localized: "Not finished"), systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                    if let text = item.extractedText {
                        Text(text)
                            .font(.subheadline)
                            .lineLimit(2)
                    }
                    if let failure = item.failure {
                        Text(failure.nextStep)
                            .font(.footnote)
                            .foregroundStyle(SeddlyColors.muted)
                    }
                    Button("Try again") { retry([item]) }
                        .buttonStyle(.seddlyPrimary)
                    if item.extractedText != nil {
                        Button("Save without AI") {
                            attempt { try services.processing.keepOnDevice(item, in: modelContext) }
                        }
                        .buttonStyle(.seddlySecondary)
                    }
                    Button("Remove") {
                        attempt { try services.processing.discard(item, in: modelContext) }
                    }
                    .buttonStyle(.seddlySecondary)
                }
                .padding(.vertical, SeddlySpacing.xs)
            }
            if stoppedItems.count > 1 {
                Button("Try all again") { retry(stoppedItems) }
            }
        }
        .disabled(services.processing.isRunning)
    }

    private func retry(_ items: [ProcessingQueue]) {
        attempt { try services.processing.retry(items, in: modelContext) }
        Task { await services.processQueue() }
    }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            errorMessage = String(localized: "\(error.localizedDescription) Try again.")
        }
    }
}

#Preview {
    ReviewQueueView().previewServices()
}
