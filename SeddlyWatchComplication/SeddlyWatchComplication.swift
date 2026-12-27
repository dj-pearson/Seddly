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

    private var isOverdue: Bool { entry.overdueCount > 0 }

    var body: some View {
        AccessoryCountView(
            overdueCount: entry.overdueCount, openCount: entry.openCount,
            urgentName: entry.mostUrgent?.entityName, urgentSummary: entry.mostUrgent?.summary
        )
        .widgetURL(URL(string: "seddly-watch://ledger?filter=\(isOverdue ? "overdue" : "all")"))
        .containerBackground(.clear, for: .widget)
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
