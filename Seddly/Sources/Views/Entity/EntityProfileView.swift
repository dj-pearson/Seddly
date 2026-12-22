import SwiftUI

struct EntityProfileView: View {
    let entity: LocalEntity
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscriptionService
    @State private var disputeSummary: String?
    @State private var isGeneratingSummary = false
    @State private var showingSummary = false
    @State private var summaryError: String?

    var body: some View {
        List {
            Section {
                HStack {
                    StatView(title: "Total", value: "\(entity.totalCommitments)")
                    Divider()
                    StatView(title: "Fulfilled", value: "\(entity.fulfilledCount)")
                    Divider()
                    StatView(title: "Overdue", value: "\(entity.overdueCount)")
                    Divider()
                    StatView(
                        title: "Rate",
                        value: entity.fulfillmentRate.formatted(.percent.precision(.fractionLength(0)))
                    )
                }
                .padding(.vertical, 8)

                // Accountability Score
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 6)
                            .frame(width: 50, height: 50)
                        Circle()
                            .trim(from: 0, to: Double(entity.accountabilityScore ?? 0) / 100.0)
                            .stroke(scoreColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .frame(width: 50, height: 50)
                            .rotationEffect(.degrees(-90))
                        Text(entity.accountabilityGrade ?? "–")
                            .font(.title3.bold())
                            .foregroundStyle(scoreColor)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accountability Score")
                            .font(.subheadline.weight(.medium))
                        Text(entity.accountabilityScore.map { "\($0)/100" } ?? "Not enough data yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    ShareLink(item: entity.shareableScoreCard) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline)
                    }
                }
                .padding(.vertical, 4)

                if let avgDays = averageFulfillmentDays {
                    HStack {
                        Image(systemName: "clock")
                            .foregroundStyle(.secondary)
                        Text("Average fulfillment: \(avgDays) days")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if subscriptionService.currentTier >= .proPlus {
                Section {
                    Button {
                        generateDisputeSummary()
                    } label: {
                        HStack {
                            Label("Generate Dispute Summary", systemImage: "doc.text")
                            Spacer()
                            if isGeneratingSummary {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isGeneratingSummary || entity.commitments.isEmpty)

                    NavigationLink {
                        EscalationLetterView(entity: entity)
                    } label: {
                        Label("Draft Escalation Letter", systemImage: "envelope.badge.person.crop")
                    }
                    .disabled(entity.commitments.isEmpty)

                    if let summaryError {
                        HStack {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            Text("\(summaryError) This is the version made on your device.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Retry") {
                                generateDisputeSummary()
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }

            Section("Timeline") {
                ForEach(entity.commitments.sorted { $0.createdAt > $1.createdAt }) { commitment in
                    NavigationLink(value: commitment) {
                        HStack(spacing: 12) {
                            // Timeline node
                            VStack(spacing: 2) {
                                Circle()
                                    .fill(nodeColor(for: commitment))
                                    .frame(width: 12, height: 12)
                                Text(commitment.status.label)
                                    .font(.system(size: 8))
                                    .foregroundStyle(nodeColor(for: commitment))
                                    .lineLimit(1)
                            }
                            .frame(width: 40)
                            .accessibilityLabel("Status: \(commitment.status.label)")

                            VStack(alignment: .leading, spacing: 2) {
                                Text(commitment.summary)
                                    .font(.subheadline)
                                    .lineLimit(2)

                                HStack {
                                    Text(commitment.createdAt, style: .date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)

                                    if let deadline = commitment.deadline {
                                        Text("Due: \(deadline, style: .date)")
                                            .font(.caption)
                                            .foregroundStyle(commitment.isOverdue ? .red : .secondary)
                                    }
                                }

                                Text(commitment.status.label)
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .foregroundStyle(nodeColor(for: commitment))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(entity.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: LocalCommitment.self) { commitment in
            CommitmentDetailView(commitment: commitment)
        }
        .sheet(isPresented: $showingSummary) {
            if let disputeSummary {
                DisputeSummaryView(
                    entityName: entity.name,
                    summary: disputeSummary
                )
            }
        }
    }

    private var averageFulfillmentDays: Int? {
        let fulfilled = entity.commitments.filter { $0.status == .fulfilled }
        guard !fulfilled.isEmpty else { return nil }

        let totalDays = fulfilled.reduce(0) { sum, commitment in
            let days = Calendar.current.dateComponents(
                [.day],
                from: commitment.createdAt,
                to: commitment.updatedAt
            ).day ?? 0
            return sum + days
        }

        return totalDays / fulfilled.count
    }

    private var scoreColor: Color {
        switch entity.accountabilityScore {
        case nil: .secondary
        case .some(80...): .green
        case .some(60..<80): .yellow
        case .some(40..<60): .orange
        case .some: .red
        }
    }

    private func nodeColor(for commitment: LocalCommitment) -> Color {
        switch commitment.status {
        case .pending: .blue
        case .fulfilled: .green
        case .overdue: .red
        case .disputed: .orange
        case .dismissed: .gray
        }
    }

    /// The AI version, or the one made on the device together with the reason.
    private func generateDisputeSummary() {
        isGeneratingSummary = true
        summaryError = nil
        Task {
            do {
                disputeSummary = try await services.disputeSummary(for: entity)
            } catch {
                summaryError = error.localizedDescription
                disputeSummary = DisputeSummaryService.generateLocalSummary(
                    entityName: entity.name, commitments: entity.commitments
                )
            }
            isGeneratingSummary = false
            showingSummary = true
        }
    }
}

private struct StatView: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
