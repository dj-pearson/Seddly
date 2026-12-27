import SwiftUI

struct WatchLedgerView: View {
    private enum Filter: String {
        case all, overdue, pending
    }

    @Environment(WatchLedger.self) private var ledger
    @Environment(\.scenePhase) private var scenePhase
    @State private var filter = Filter.all
    /// Asked about first: the phone closes the commitment at once, and the
    /// watch can't reopen it.
    @State private var fulfilling: WatchSnapshot.Item?

    private var items: [WatchSnapshot.Item] { ledger.snapshot?.items ?? [] }

    private func overdue(at date: Date) -> [WatchSnapshot.Item] {
        filter == .pending ? [] : items.filter { Self.isOverdue($0, at: date) }
    }

    private func upcoming(at date: Date) -> [WatchSnapshot.Item] {
        filter == .overdue ? [] : items.filter { !Self.isOverdue($0, at: date) }
    }

    static func isOverdue(_ item: WatchSnapshot.Item, at date: Date) -> Bool {
        DeadlineRules.isOverdue(status: item.status, deadline: item.deadline, now: date)
    }

    var body: some View {
        NavigationStack {
            Group {
                if ledger.snapshot == nil {
                    ContentUnavailableView(
                        "Not connected yet",
                        systemImage: "iphone.slash",
                        description: Text("Open Seddly on your iPhone once to load your commitments.")
                    )
                } else if items.isEmpty {
                    ContentUnavailableView(
                        "Nothing open",
                        systemImage: "checkmark.circle",
                        description: Text("Add commitments in Seddly on your iPhone.")
                    )
                } else {
                    list
                }
            }
            .navigationTitle("Seddly")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        ledger.requestSnapshot()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { ledger.requestSnapshot() }
        }
        .confirmationDialog(
            "Mark as fulfilled?",
            isPresented: Binding(get: { fulfilling != nil }, set: { if !$0 { fulfilling = nil } }),
            titleVisibility: .visible,
            presenting: fulfilling
        ) { item in
            Button("Mark as fulfilled") { ledger.fulfill(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.summary)
        }
        .onOpenURL { url in
            // The complication links here with seddly-watch://ledger?filter=…
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard url.host == "ledger", let value = query?.first(where: { $0.name == "filter" })?.value else { return }
            filter = Filter(rawValue: value) ?? .all
        }
    }

    private var list: some View {
        TimelineView(.everyMinute) { timeline in
            let overdue = overdue(at: timeline.date)
            let upcoming = upcoming(at: timeline.date)
            List {
                status
                if filter != .all {
                    Button("Show all") { filter = .all }
                }
                if !overdue.isEmpty {
                    Section("Overdue") {
                        ForEach(overdue) { row($0, isOverdue: true) }
                    }
                }
                if !upcoming.isEmpty {
                    Section("Open") {
                        ForEach(upcoming) { row($0, isOverdue: false) }
                    }
                }
                if let snapshot = ledger.snapshot, snapshot.openCount > snapshot.items.count {
                    Text("\(snapshot.openCount - snapshot.items.count) more on your iPhone")
                        .font(.caption2)
                        .foregroundStyle(SeddlyColors.muted)
                }
            }
        }
    }

    private func row(_ item: WatchSnapshot.Item, isOverdue: Bool) -> some View {
        WatchCommitmentRow(item: item, isOverdue: isOverdue) { fulfilling = item }
            .swipeActions(edge: .trailing) {
                Button {
                    fulfilling = item
                } label: {
                    Label("Fulfilled", systemImage: "checkmark.circle.fill")
                }
                // The fill accent, which white text is readable on. The watch's
                // accent colour is the lighter text accent.
                .tint(Color(BrandPalette.accent))
            }
    }

    private var status: some View {
        HStack(spacing: 6) {
            Image(systemName: statusIcon)
            Text(statusText)
            Spacer()
            if let date = ledger.snapshot?.generatedAt {
                Text(date, style: .relative)
            }
        }
        .font(.caption2)
        .foregroundStyle(SeddlyColors.muted)
        .accessibilityElement(children: .combine)
    }

    private var statusIcon: String {
        switch ledger.connection {
        case .upToDate: "checkmark.circle"
        case .requesting: "arrow.triangle.2.circlepath"
        case .waiting: "clock"
        case .unreachable: "iphone.slash"
        }
    }

    private var statusText: LocalizedStringKey {
        switch ledger.connection {
        case .upToDate: "Up to date"
        case .requesting: "Updating…"
        case .waiting: "Last update"
        case .unreachable: "iPhone not in reach"
        }
    }
}

struct WatchCommitmentRow: View {
    let item: WatchSnapshot.Item
    let isOverdue: Bool
    let onFulfill: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.entityName)
                .font(.caption2)
                .foregroundStyle(SeddlyColors.muted)
            Text(item.summary)
                .font(.caption)
                .lineLimit(3)
            if let deadline = item.deadline {
                Label {
                    Text(deadline, format: .dateTime.weekday().day().month())
                } icon: {
                    Image(systemName: isOverdue ? "exclamationmark.triangle.fill" : "calendar")
                }
                .font(.caption2)
                .foregroundStyle(isOverdue ? SeddlyColors.overdue : SeddlyColors.muted)
            }
        }
        .accessibilityElement(children: .combine)
        // Swiping is hard to discover, and hard for some people to do.
        .accessibilityAction(named: "Mark as fulfilled", onFulfill)
    }
}
