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
    @State private var isPlanFull = false
    @State private var showsPlans = false
    @Query(
        filter: #Predicate<LocalCommitment> { $0.needsAIProcessing == true },
        sort: \LocalCommitment.createdAt,
        order: .reverse
    )
    private var pendingReview: [LocalCommitment]
    @State private var searchText = ""
    @State private var removing: ProcessingQueue?
    @State private var lastDismissal: Dismissal?
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverRunning
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlRunning

    /// How an item was before "Dismiss", so it can come back.
    private struct Dismissal: Identifiable {
        let id = UUID()
        let commitment: LocalCommitment
        let status: CommitmentStatus
        let isHeldByPlan: Bool
    }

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
                if isPlanFull {
                    Button("See plans") { showsPlans = true }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $showsPlans) { SubscriptionSheet() }
            .confirmationDialog(
                "Remove this screenshot from the queue?",
                isPresented: Binding(read: { removing != nil }, write: { if !$0 { removing = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { item in
                Button("Remove", role: .destructive) {
                    attempt { try services.processing.discard(item, in: modelContext) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Seddly stops checking it and won't add it again. The screenshot stays in your photo library.")
            }
            .safeAreaInset(edge: .bottom) { undoBar }
        }
        .modifier(ReviewSheetSizing())
    }

    @ViewBuilder
    private var undoBar: some View {
        if let lastDismissal {
            let lifetime = LedgerNotice.undoLifetime(
                isVoiceOverRunning: isVoiceOverRunning, isSwitchControlRunning: isSwitchControlRunning
            )
            NoticeBar(icon: "arrow.uturn.backward", text: String(localized: "Dismissed"), actionTitle: String(localized: "Undo")) {
                SeddlyMotion.run { undoDismissal(lastDismissal) }
            }
            .padding(.horizontal, SeddlySpacing.xl)
            .padding(.bottom, SeddlySpacing.md)
            .task(id: lastDismissal.id) {
                SeddlyAnnouncement.post(String(localized: "Dismissed"))
                guard let lifetime else { return }
                try? await Task.sleep(for: lifetime)
                if !Task.isCancelled { SeddlyMotion.run { self.lastDismissal = nil } }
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
                    if commitment.isHeldByPlan, let limit = services.subscription.currentTier.activeLimit {
                        Label(
                            "The Free plan tracks \(limit) active promises, so this one waits here. Finish one or upgrade to keep it.",
                            systemImage: "tray.full"
                        )
                        .font(.footnote)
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
            Text("Keep the real ones. Until then they don't count as active and send no reminders.")
        }
    }

    private func keep(_ commitment: LocalCommitment) {
        do {
            try services.store.keepReviewed(commitment)
        } catch {
            isPlanFull = error is PlanLimit.Reached
            errorMessage = isPlanFull
                ? error.localizedDescription : String(localized: "\(error.localizedDescription) Try again.")
            return
        }
        ClassifierFeedbackService.recordAutoDetection()
    }

    private func dismissItem(_ commitment: LocalCommitment) {
        let before = Dismissal(commitment: commitment, status: commitment.status, isHeldByPlan: commitment.isHeldByPlan)
        services.store.finish([commitment], as: .dismissed)
        ClassifierFeedbackService.recordDismissal()
        SeddlyMotion.run { lastDismissal = before }
    }

    /// Puts the item back in the queue, as it was.
    private func undoDismissal(_ dismissal: Dismissal) {
        lastDismissal = nil
        guard dismissal.commitment.modelContext != nil else { return }
        services.store.update(dismissal.commitment) {
            $0.status = dismissal.status
            $0.needsAIProcessing = true
            $0.isHeldByPlan = dismissal.isHeldByPlan
        }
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
                    Button("Remove", role: .destructive) { removing = item }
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
            isPlanFull = false
            errorMessage = String(localized: "\(error.localizedDescription) Try again.")
        }
    }
}

/// On iPad a form sheet showed two items and cut the third in half. A page
/// sheet uses nearly the full height; on iPhone the sheet is full height anyway.
private struct ReviewSheetSizing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.presentationSizing(.page)
        } else {
            content.presentationDetents([.large])
        }
    }
}

#Preview {
    ReviewQueueView().previewServices()
}
