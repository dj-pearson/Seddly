import SwiftUI
import WidgetKit

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let overdueCount: Int
    let openCount: Int
    let mostUrgent: WatchSnapshot.Item?

    init(date: Date, overdueCount: Int, openCount: Int, mostUrgent: WatchSnapshot.Item?) {
        self.date = date
        self.overdueCount = overdueCount
        self.openCount = openCount
        self.mostUrgent = mostUrgent
    }

    init(_ snapshot: WatchSnapshot, at date: Date) {
        self.init(
            date: date, overdueCount: snapshot.overdueCount(at: date), openCount: snapshot.openCount,
            mostUrgent: snapshot.items.first
        )
    }

    /// For the widget gallery, where no real data may be shown.
    static let example = WatchComplicationEntry(date: .now, overdueCount: 1, openCount: 3, mostUrgent: .init(
        id: UUID(), entityName: "Landlord", summary: "Fix the leak", deadline: nil, dollarAmount: nil, status: .overdue
    ))
}

struct WatchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchComplicationEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (WatchComplicationEntry) -> Void) {
        completion(context.isPreview ? .example : WatchComplicationEntry(current, at: .now))
    }

    /// The watch app reloads this when data changes. In between, the numbers
    /// change only when a day ends.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchComplicationEntry>) -> Void) {
        let snapshot = current
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let days = (1...3).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        completion(Timeline(entries: ([.now] + days).map { WatchComplicationEntry(snapshot, at: $0) }, policy: .atEnd))
    }

    private var current: WatchSnapshot { WatchSnapshotStore().load() ?? .empty }
}

struct WatchComplicationView: View {
    let entry: WatchComplicationEntry
    @Environment(\.widgetFamily) private var family

    private var isOverdue: Bool { entry.overdueCount > 0 }
    private var count: Int { isOverdue ? entry.overdueCount : entry.openCount }
    private var tint: Color { isOverdue ? SeddlyColors.overdue : .primary }

    var body: some View {
        content
            .widgetURL(URL(string: "seddly-watch://ledger?filter=\(isOverdue ? "overdue" : "all")"))
            .containerBackground(.clear, for: .widget)
    }

    private var countText: Text { isOverdue ? Text("\(count) overdue") : Text("\(count) open") }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryCorner: corner
        case .accessoryInline: countText
        default: circular
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(count, format: .number)
                    .font(.title2.bold())
                    .foregroundStyle(tint)
                Text(isOverdue ? "overdue" : "open")
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(SeddlyColors.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(countText)
    }

    private var rectangular: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                countText
                    .font(.headline)
                    .foregroundStyle(tint)
                if let item = entry.mostUrgent {
                    Text(item.entityName)
                        .font(.caption)
                    Text(item.summary)
                        .font(.caption2)
                        .foregroundStyle(SeddlyColors.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var corner: some View {
        Text(count, format: .number)
            .font(.title.bold())
            .foregroundStyle(tint)
            .widgetLabel(isOverdue ? "overdue" : "open")
    }
}

struct SeddlyWatchComplication: Widget {
    let kind = "SeddlyWatchComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            WatchComplicationView(entry: entry)
        }
        .configurationDisplayName("Commitments")
        .description("How many commitments are open or overdue.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

#Preview(as: .accessoryCircular) {
    SeddlyWatchComplication()
} timeline: {
    WatchComplicationEntry.example
}
