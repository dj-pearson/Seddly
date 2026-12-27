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
    /// App Lock is on: only the numbers are shown.
    var isLocked = false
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
        // The models stop working when their context goes away.
        let context = ModelContext(container)
        defer { withExtendedLifetime(context) {} }
        let open = CommitmentStore.openCommitments(in: context).filter { !$0.isSnoozed }
        let isLocked = AppGroupDefaults.isAppLockOn
        return dates.map { date in
            let isOverdue = { (commitment: LocalCommitment) in
                DeadlineRules.isOverdue(status: commitment.status, deadline: commitment.deadline, now: date)
            }
            return SeddlyWidgetEntry(
                date: date,
                overdueCount: open.filter(isOverdue).count,
                openCount: open.count,
                isLocked: isLocked,
                topCommitments: isLocked ? [] : open.prefix(5).map {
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
        sample(String(localized: "Landlord"), String(localized: "Fix the kitchen tap"), days: -2),
        sample(String(localized: "Cable Co"), String(localized: "Refund $45 for the outage"), days: 1),
        sample(String(localized: "Acme Corp"), String(localized: "Pay the March invoice"), days: 4),
    ])

    private static func sample(_ name: String, _ summary: String, days: Int) -> WidgetCommitment {
        WidgetCommitment(
            id: UUID(), entityName: name, summary: summary,
            deadline: Calendar.current.date(byAdding: .day, value: days, to: .now), isOverdue: days < 0
        )
    }
}

// MARK: - Views

struct SeddlyWidgetEntryView: View {
    let entry: SeddlyWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if entry.isAvailable {
            switch family {
            case .systemMedium: medium
            case .systemLarge: large(rows: 4)
            case .systemExtraLarge: large(rows: 5)
            case .accessoryCircular, .accessoryRectangular, .accessoryInline: accessory
            default: small
            }
        } else if family == .accessoryInline {
            Text("Open Seddly")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                Text("Open Seddly to load your commitments")
                    .font(.footnote)
            }
            .foregroundStyle(SeddlyColors.muted)
        }
    }

    /// The Lock Screen, as on the watch.
    private var accessory: some View {
        let urgent = entry.topCommitments.first { $0.isOverdue } ?? entry.topCommitments.first
        return AccessoryCountView(
            overdueCount: entry.overdueCount, openCount: entry.openCount,
            urgentName: urgent?.entityName, urgentSummary: urgent?.summary
        )
        .widgetURL(urgent?.url)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            name
            Spacer(minLength: 0)
            if entry.openCount == 0 {
                Image(systemName: "checkmark.circle")
                    .font(.title2)
                    .foregroundStyle(SeddlyColors.fulfilled)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                nothingOpen
            } else {
                count
                if let next = entry.topCommitments.first {
                    Text(next.entityName)
                        .font(.footnote)
                        .foregroundStyle(SeddlyColors.muted)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(entry.topCommitments.first?.url)
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                name
                Spacer(minLength: 0)
                count
            }
            VStack(alignment: .leading, spacing: 8) {
                if entry.topCommitments.isEmpty { nothingOpen }
                ForEach(entry.topCommitments.prefix(2)) { commitment in
                    CommitmentLink(url: commitment.url) { WidgetRow(commitment: commitment) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func large(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                name
                Spacer()
                count
            }
            if entry.topCommitments.isEmpty { nothingOpen }
            ForEach(entry.topCommitments.prefix(rows)) { commitment in
                Divider()
                HStack(spacing: 8) {
                    CommitmentLink(url: commitment.url) { WidgetRow(commitment: commitment) }
                    Button(intent: FulfillCommitmentIntent(commitmentID: commitment.id.uuidString)) {
                        Image(systemName: "checkmark.circle")
                            .font(.title2)
                            .foregroundStyle(SeddlyColors.fulfilled)
                            .widgetAccentable()
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mark as fulfilled: \(commitment.summary)")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var name: some View {
        Text(verbatim: "Seddly")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(SeddlyColors.accentText)
            .widgetAccentable()
    }

    private var count: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(entry.overdueCount > 0 ? entry.overdueCount : entry.openCount, format: .number)
                .font(.title.bold())
                .widgetAccentable()
            Text(entry.overdueCount > 0 ? "overdue" : "open")
                .font(.footnote)
        }
        .foregroundStyle(entry.overdueCount > 0 ? SeddlyColors.overdue : .primary)
        .accessibilityElement(children: .combine)
    }

    private var nothingOpen: some View {
        Text(entry.isLocked && entry.openCount > 0 ? "Open Seddly to see them" : "No open commitments")
            .font(.footnote)
            .foregroundStyle(SeddlyColors.muted)
    }
}

private struct WidgetRow: View {
    let commitment: WidgetCommitment

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(commitment.summary)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            HStack(spacing: 4) {
                if commitment.isOverdue { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Overdue") }
                Text(commitment.entityName)
                if let deadline = commitment.deadline {
                    Text(deadline, format: .dateTime.month(.abbreviated).day())
                }
            }
            .font(.caption)
            .lineLimit(1)
            .foregroundStyle(commitment.isOverdue ? SeddlyColors.overdue : SeddlyColors.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
        .supportedFamilies([
            .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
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
#Preview(as: .accessoryRectangular) { SeddlyWidget() } timeline: { SeddlyWidgetEntry.example }
#Preview(as: .systemSmall) { SeddlyWidget() } timeline: { SeddlyWidgetEntry(date: .now) }
