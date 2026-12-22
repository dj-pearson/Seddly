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
            Group {
                if pendingReview.isEmpty && stoppedItems.isEmpty {
                    ContentUnavailableView(
                        "All Caught Up",
                        systemImage: "checkmark.circle",
                        description: Text("No commitments need your review right now.")
                    )
                } else if filteredReview.isEmpty && !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    List {
                        if searchText.isEmpty && !stoppedItems.isEmpty { stoppedSection }

                        if !filteredReview.isEmpty {
                            Section {
                                Text("Seddly isn't sure about these. Keep the real commitments and dismiss the rest.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        ForEach(filteredReview) { commitment in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(commitment.entityName)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    ConfidenceBadgeView(score: commitment.confidenceScore)
                                }

                                Text(commitment.summary)
                                    .font(.body)

                                if let reasoning = commitment.aiReasoning {
                                    Text(reasoning)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                HStack {
                                    Button {
                                        services.store.update(commitment) { $0.needsAIProcessing = false }
                                        ClassifierFeedbackService.recordAutoDetection()
                                    } label: {
                                        Label("Keep", systemImage: "checkmark")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button {
                                        services.store.update(commitment) {
                                            $0.status = .dismissed
                                            $0.needsAIProcessing = false
                                        }
                                        ClassifierFeedbackService.recordDismissal()
                                    } label: {
                                        Label("Dismiss", systemImage: "xmark")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Review Queue")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search by name or summary")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Something went wrong", isPresented: Binding(
                read: { errorMessage != nil }, write: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var stoppedSection: some View {
        Section {
            ForEach(stoppedItems) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Label(item.failure?.title ?? "Not finished", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                    if let text = item.extractedText {
                        Text(text)
                            .font(.caption)
                            .lineLimit(2)
                    }
                    if let failure = item.failure {
                        Text(failure.nextStep)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Retry") { retry([item]) }
                            .buttonStyle(.borderedProminent)
                        if item.extractedText != nil {
                            Button("Save Without AI") {
                                attempt { try services.processing.keepOnDevice(item, in: modelContext) }
                            }
                            .buttonStyle(.bordered)
                        }
                        Button("Remove", role: .destructive) {
                            attempt { try services.processing.discard(item, in: modelContext) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
            if stoppedItems.count > 1 {
                Button("Retry All") { retry(stoppedItems) }
            }
        } header: {
            Text("Not finished")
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
            errorMessage = "This wasn't saved: \(error.localizedDescription) Try again."
        }
    }
}

#Preview {
    ReviewQueueView().previewServices()
}
