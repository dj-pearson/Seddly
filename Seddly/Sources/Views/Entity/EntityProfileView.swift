import SwiftUI

struct EntityProfileView: View {
    let entity: LocalEntity
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscription
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var summary: DisputeSummary?
    @State private var isWriting = false
    @State private var isConfirming = false

    private var timeline: [LocalCommitment] {
        LedgerViewModel.shownHistory(entity.commitments, tier: subscription.currentTier)
            .sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        List {
            Section {
                scoreRow
                stats
            }
            documentSection
            Section("Timeline") {
                ForEach(timeline) { commitment in
                    NavigationLink(value: LedgerRoute.commitment(commitment)) {
                        CommitmentTimelineRow(commitment: commitment)
                    }
                }
            }
            if entity.commitments.count > timeline.count {
                Section {
                    HiddenHistoryText(count: entity.commitments.count - timeline.count)
                    NavigationLink("See plans") { SubscriptionView() }
                }
            }
        }
        .navigationTitle(entity.name)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: entity.shareableScoreCard) {
                    Label("Share this overview", systemImage: "square.and.arrow.up")
                }
            }
        }
        .sheet(item: $summary) { DisputeSummaryView(summary: $0) }
    }

    // MARK: - Overview

    private var stats: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SeddlySpacing.lg))
            : AnyLayout(HStackLayout(alignment: .top, spacing: SeddlySpacing.md))
        return layout {
            stat("Commitments", entity.totalCommitments.formatted())
            stat("Fulfilled", entity.fulfilledCount.formatted(), color: SeddlyColors.fulfilled)
            stat("Overdue", entity.overdueCount.formatted(), color: SeddlyColors.overdue)
        }
        .padding(.vertical, SeddlySpacing.xs)
    }

    private func stat(_ title: LocalizedStringKey, _ value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xxs) {
            Text(value)
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(color)
            Text(title)
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var scoreRow: some View {
        VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
            if let rate = entity.score.rate, let explanation = entity.scoreExplanation {
                Text(rate, format: .percent.precision(.fractionLength(0)))
                    .font(.largeTitle.bold())
                    .monospacedDigit()
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(SeddlyColors.muted)
            } else {
                Text("Not enough data")
                    .font(.title2.bold())
                Text("A score appears once a commitment has been fulfilled or missed.")
                    .font(.subheadline)
                    .foregroundStyle(SeddlyColors.muted)
            }
        }
        .padding(.vertical, SeddlySpacing.xs)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("person.score")
    }

    // MARK: - Documents

    @ViewBuilder
    private var documentSection: some View {
        if subscription.currentTier >= .proPlus {
            Section("Documents") {
                Button {
                    isConfirming = true
                } label: {
                    LabeledContent {
                        if isWriting { ProgressView() }
                    } label: {
                        Label("Dispute summary", systemImage: "doc.text")
                    }
                }
                .disabled(isWriting || entity.commitments.isEmpty)
                .confirmationDialog("Dispute summary", isPresented: $isConfirming, titleVisibility: .visible) {
                    Button("Send and write with AI") { Task { await writeWithAI() } }
                    Button("Make a timeline on this device") { summary = localSummary() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("With AI, the name, promises, dates, amounts and statuses go to Seddly's server, hosted by Supabase, and then to Anthropic. Notes and screenshots aren't sent.")
                }

                NavigationLink(value: LedgerRoute.letter(entity)) {
                    Label("Escalation letter", systemImage: "envelope")
                }
                .disabled(entity.commitments.isEmpty)
            }
        } else {
            Section {
                NavigationLink {
                    SubscriptionView()
                } label: {
                    Label("Dispute summaries and letters come with Pro+", systemImage: "doc.text")
                }
            }
        }
    }

    private func localSummary(because problem: String? = nil) -> DisputeSummary {
        DisputeSummary(
            entityName: entity.name,
            text: DisputeSummaryService.generateLocalSummary(entityName: entity.name, commitments: entity.commitments),
            problem: problem
        )
    }

    private func writeWithAI() async {
        isWriting = true
        defer { isWriting = false }
        do {
            summary = DisputeSummary(
                entityName: entity.name, text: try await services.disputeSummary(for: entity), isWrittenByAI: true
            )
        } catch {
            summary = localSummary(because: error.localizedDescription)
        }
    }
}

struct DisputeSummary: Identifiable {
    let id = UUID()
    let entityName: String
    let text: String
    /// Why this is the version made on the device, if AI was asked for.
    var problem: String?
    /// Claude wrote it. Otherwise it was put together from the records.
    var isWrittenByAI = false
}
