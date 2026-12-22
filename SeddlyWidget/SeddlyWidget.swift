import AppIntents
import SwiftData
import SwiftUI
import WidgetKit

// MARK: - Entry

struct SeddlyWidgetEntry: TimelineEntry {
    let date: Date
    /// False when the store could not be read, so the widget doesn't claim that
    /// nothing is open.
    var isAvailable = true
    var overdueCount = 0
    var openCount = 0
    var topCommitments: [WidgetCommitment] = []
}

struct WidgetCommitment: Identifiable {
    let id: UUID
    let entityName: String
    let summary: String
    let deadline: Date?
    let isOverdue: Bool

    var url: URL? { DeepLink.url(forCommitment: id) }
}

// MARK: - Timeline

struct SeddlyWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SeddlyWidgetEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (SeddlyWidgetEntry) -> Void) {
        completion(context.isPreview ? .example : entries(at: [.now])[0])
    }

    /// The app reloads widgets on every change. In between, the content only
    /// changes when a day ends and something becomes overdue.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SeddlyWidgetEntry>) -> Void) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = (1...3).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        completion(Timeline(entries: entries(at: [.now] + days), policy: .atEnd))
    }

    /// One entry per date, never empty.
    private func entries(at dates: [Date]) -> [SeddlyWidgetEntry] {
        guard let container = try? SharedModelContainer.shared.get() else {
            return dates.map { SeddlyWidgetEntry(date: $0, isAvailable: false) }
        }
        let open = CommitmentStore.openCommitments(in: ModelContext(container)).filter { !$0.isSnoozed }
        return dates.map { date in
            let isOverdue = { (commitment: LocalCommitment) in
                DeadlineRules.isOverdue(status: commitment.status, deadline: commitment.deadline, now: date)
            }
            return SeddlyWidgetEntry(
                date: date,
                overdueCount: open.filter(isOverdue).count,
                openCount: open.count,
                topCommitments: open.prefix(5).map {
                    WidgetCommitment(
                        id: $0.id, entityName: $0.entityName, summary: $0.summary,
                        deadline: $0.deadline, isOverdue: isOverdue($0)
                    )
                }
            )
        }
    }
}

extension SeddlyWidgetEntry {
    /// Sample content for the widget gallery and previews.
    static let example = SeddlyWidgetEntry(date: .now, overdueCount: 1, openCount: 3, topCommitments: [
        sample("Landlord", "Fix the kitchen tap", days: -2),
        sample("Cable Co", "Refund $45 for the outage", days: 1),
        sample("Acme Corp", "Pay the March invoice", days: 4),
    ])

    private static func sample(_ name: String, _ summary: String, days: Int) -> WidgetCommitment {
        WidgetCommitment(
            id: UUID(), entityName: name, summary: summary,
            deadline: Calendar.current.date(byAdding: .day, value: days, to: .now), isOverdue: days < 0
        )
    }
}

// MARK: - Widget Views

struct SeddlyWidgetEntryView: View {
    var entry: SeddlyWidgetEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        if entry.isAvailable { content } else { unavailable }
    }

    private var unavailable: some View {
        VStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle")
            Text("Open Seddly to load your commitments")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemSmall:
            smallWidget
        case .systemMedium:
            mediumWidget
        case .systemLarge:
            largeWidget
        default:
            smallWidget
        }
    }

    // MARK: Small Widget

    private var smallWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Seddly")
                    .font(.caption)
                    .fontWeight(.bold)
            }

            Spacer()

            if entry.overdueCount > 0 {
                Text("\(entry.overdueCount)")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.red)
                Text("overdue")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(entry.openCount)")
                    .font(.system(size: 44, weight: .bold))
                Text("open")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .widgetURL(smallWidgetURL)
    }

    /// Small widget links to the most urgent commitment
    private var smallWidgetURL: URL? {
        entry.topCommitments.first?.url
    }

    // MARK: Medium Widget

    private var mediumWidget: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("Seddly")
                        .font(.caption)
                        .fontWeight(.bold)
                }

                Spacer()

                HStack(spacing: 16) {
                    VStack {
                        Text("\(entry.overdueCount)")
                            .font(.title)
                            .fontWeight(.bold)
                            .foregroundStyle(entry.overdueCount > 0 ? Color.red : Color.primary)
                        Text("Overdue")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    VStack {
                        Text("\(entry.openCount)")
                            .font(.title)
                            .fontWeight(.bold)
                        Text("Open")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            if !entry.topCommitments.isEmpty {
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(entry.topCommitments.prefix(3)) { commitment in
                        CommitmentLink(url: commitment.url) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(commitment.isOverdue ? Color.red : Color.orange)
                                    .frame(width: 6, height: 6)
                                Text(commitment.entityName)
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .padding()
    }

    // MARK: Large Widget — Commitment Timeline with Interactive Buttons

    private var largeWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header
            HStack {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Seddly")
                    .font(.headline)
                    .fontWeight(.bold)

                Spacer()

                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        Text("\(entry.overdueCount)")
                            .font(.title3.bold())
                            .foregroundStyle(entry.overdueCount > 0 ? Color.red : Color.primary)
                        Text("Overdue")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 0) {
                        Text("\(entry.openCount)")
                            .font(.title3.bold())
                        Text("Open")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.bottom, 4)

            Divider()

            if entry.topCommitments.isEmpty {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title)
                            .foregroundStyle(.secondary)
                        Text("No open commitments")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Spacer()
            } else {
                // Commitment timeline list with interactive buttons
                ForEach(entry.topCommitments.prefix(5)) { commitment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(commitment.isOverdue ? Color.red : Color.orange)
                                .frame(width: 8, height: 8)

                            Text(commitment.entityName)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .lineLimit(1)

                            Spacer()

                            if let deadline = commitment.deadline {
                                Text(deadline, format: .dateTime.month().day())
                                    .font(.caption2)
                                    .foregroundStyle(commitment.isOverdue ? Color.red : Color.secondary)
                            }
                        }

                        HStack {
                            CommitmentLink(url: commitment.url) {
                                Text(commitment.summary)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            Spacer()

                            // Interactive buttons (iOS 17+)
                            HStack(spacing: 8) {
                                Button(intent: FulfillCommitmentIntent(commitmentID: commitment.id.uuidString)) {
                                    Image(systemName: "checkmark.circle")
                                        .font(.body)
                                        .foregroundStyle(.green)
                                        .accessibilityLabel("Mark fulfilled")
                                }
                                .buttonStyle(.plain)

                                Button(intent: DismissCommitmentIntent(commitmentID: commitment.id.uuidString)) {
                                    Image(systemName: "xmark.circle")
                                        .font(.body)
                                        .foregroundStyle(.gray)
                                        .accessibilityLabel("Dismiss")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 2)

                    if commitment.id != entry.topCommitments.prefix(5).last?.id {
                        Divider()
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding()
    }
}

/// A link, or just its label if there is no address.
private struct CommitmentLink<Label: View>: View {
    let url: URL?
    @ViewBuilder let label: Label

    var body: some View {
        if let url { Link(destination: url) { label } } else { label }
    }
}

// MARK: - Widget Configuration

struct SeddlyWidget: Widget {
    let kind = "SeddlyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SeddlyWidgetProvider()) { entry in
            SeddlyWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Commitments")
        .description("See open and overdue commitments at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct SeddlyWidgetBundle: WidgetBundle {
    var body: some Widget {
        SeddlyWidget()
        CommitmentLiveActivityWidget()
    }
}

// MARK: - Previews

#Preview(as: .systemSmall) { SeddlyWidget() } timeline: { SeddlyWidgetEntry.example }
#Preview(as: .systemMedium) { SeddlyWidget() } timeline: { SeddlyWidgetEntry.example }
#Preview(as: .systemLarge) { SeddlyWidget() } timeline: { SeddlyWidgetEntry.example }
