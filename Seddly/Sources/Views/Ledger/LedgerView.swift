import SwiftData
import SwiftUI

/// The main screen. A stack on iPhone and three columns on iPad, with the same
/// rows, notices, sheets and actions.
struct LedgerView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var undoManager
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscription
    @Query(sort: \LocalCommitment.createdAt, order: .reverse) private var commitments: [LocalCommitment]
    @Query(
        filter: #Predicate<ProcessingQueue> { $0.processingStatusRaw == "awaitingReview" },
        sort: \ProcessingQueue.createdAt
    )
    private var awaitingApproval: [ProcessingQueue]
    /// Items that stopped with a reason. The review queue lists them.
    @Query(filter: #Predicate<ProcessingQueue> { $0.processingStatusRaw == "pending" && $0.failureReasonRaw != nil })
    private var stoppedItems: [ProcessingQueue]
    @AppStorage(AppGroupDefaults.Key.lastViewed, store: AppGroupDefaults.store) private var lastViewed = 0.0
    @State private var viewModel = LedgerViewModel()
    @State private var flow = LedgerFlow()

    private var visible: [LocalCommitment] {
        LedgerViewModel.shownHistory(commitments, tier: subscription.currentTier)
    }

    private var activeCount: Int { commitments.filter(\.isActive).count }

    private var notice: LedgerNotice? {
        LedgerNotice.current(.init(
            isProcessing: services.processing.isRunning,
            textsToApprove: awaitingApproval.count,
            itemsToReview: commitments.filter(\.needsAIProcessing).count + stoppedItems.count,
            found: services.foundCount,
            isMissingConnection: subscription.currentTier >= .pro && !NetworkMonitorService.shared.isConnected,
            activeCount: activeCount,
            activeLimit: subscription.currentTier.activeLimit
        ))
    }

    var body: some View {
        layout
            .modifier(LedgerPresentation(flow: flow, viewModel: viewModel, visible: visible))
            .onChange(of: scenePhase) { _, phase in
                // Clears the "New" tags for the next visit.
                if phase == .background { lastViewed = Date.now.timeIntervalSinceReferenceDate }
            }
            .onChange(of: undoManager, initial: true) { _, manager in viewModel.undoManager = manager }
    }

    @ViewBuilder
    private var layout: some View {
        if sizeClass == .regular {
            LedgerColumns(flow: flow, viewModel: viewModel, visible: visible) { screen }
        } else {
            NavigationStack(path: $flow.path) {
                screen
                    .navigationTitle("Seddly")
                    .navigationDestination(for: LedgerRoute.self) { LedgerDestination(route: $0) }
            }
        }
    }

    private var screen: some View {
        Group {
            if commitments.isEmpty {
                EmptyLedgerView(onAdd: add) { flow.sheet = .backfill }
            } else {
                LedgerList(
                    flow: flow, viewModel: viewModel, visible: visible, hiddenCount: commitments.count - visible.count,
                    isColumn: sizeClass == .regular
                )
            }
        }
        .searchable(text: $viewModel.searchText, prompt: "Search commitments")
        .modifier(SearchShortcut())
        .toolbar { LedgerToolbar(flow: flow, viewModel: viewModel, isEmpty: commitments.isEmpty, onAdd: add) }
        .safeAreaInset(edge: .bottom) {
            LedgerNoticeSlot(
                viewModel: viewModel, notice: notice, visible: visible, onAct: act, onBulkEdit: { flow.sheet = .bulkEdit }
            )
        }
    }

    private func add() { flow.add(activeCount: activeCount, limit: subscription.currentTier.activeLimit) }

    private func act(on notice: LedgerNotice) {
        switch notice {
        case .approveTexts: flow.sheet = awaitingApproval.first.map { .approveText($0) }
        case .review: flow.sheet = .reviewQueue
        case .freeLimit: flow.sheet = .plans
        case .processing, .found, .offline: break
        }
    }
}

// MARK: - iPad

private struct LedgerColumns<Screen: View>: View {
    @Bindable var flow: LedgerFlow
    @Bindable var viewModel: LedgerViewModel
    let visible: [LocalCommitment]
    @ViewBuilder let screen: Screen
    @State private var columns = NavigationSplitViewVisibility.all

    private enum Item: Hashable {
        case all, overdue
        case person(String)
    }

    /// The filters are the truth, so the sidebar also follows the filter sheet.
    private var selection: Binding<Item?> {
        Binding(read: {
            if let name = viewModel.filterEntityName { return .person(name) }
            return viewModel.filterStatus == .overdue ? .overdue : .all
        }, write: { item in
            switch item {
            case .person(let name):
                viewModel.filterEntityName = name
                viewModel.filterStatus = nil
            case .overdue:
                viewModel.filterEntityName = nil
                viewModel.filterStatus = .overdue
            case .all, nil:
                viewModel.filterEntityName = nil
                viewModel.filterStatus = nil
            }
        })
    }

    /// Counted by name, as the rows are, so that a person merged elsewhere or
    /// not linked yet is still listed.
    private var people: [(name: String, count: Int)] {
        Dictionary(grouping: visible, by: \.entityName)
            .map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } content: {
            screen
                .navigationTitle(title)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var title: String {
        if let name = viewModel.filterEntityName { return name }
        return viewModel.filterStatus == .overdue ? String(localized: "Overdue") : String(localized: "All commitments")
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section {
                row("All commitments", systemImage: "list.bullet.clipboard", count: visible.count).tag(Item.all)
                row("Overdue", systemImage: "exclamationmark.triangle", count: visible.filter(\.isOverdue).count)
                    .tag(Item.overdue)
            }
            Section("People and companies") {
                ForEach(people, id: \.name) { person in
                    HStack {
                        Text(person.name)
                        Spacer()
                        Text("\(person.count)")
                            .foregroundStyle(SeddlyColors.muted)
                    }
                    .accessibilityElement(children: .combine)
                    .tag(Item.person(person.name))
                }
            }
        }
        .navigationTitle("Seddly")
    }

    private func row(_ title: LocalizedStringKey, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text("\(count)")
                .foregroundStyle(SeddlyColors.muted)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var detail: some View {
        if let selected = flow.path.first {
            NavigationStack(path: Binding(
                read: { Array(flow.path.dropFirst()) }, write: { flow.path = [selected] + $0 }
            )) {
                LedgerDestination(route: selected)
                    .navigationDestination(for: LedgerRoute.self) { LedgerDestination(route: $0) }
            }
            // Otherwise the state of the previous item would carry over.
            .id(selected)
        } else {
            ContentUnavailableView(
                "No commitment selected", systemImage: "doc.text",
                description: Text("Choose one from the list to see its details.")
            )
        }
    }
}

// MARK: - List

private struct LedgerList: View {
    @Bindable var flow: LedgerFlow
    let viewModel: LedgerViewModel
    let visible: [LocalCommitment]
    let hiddenCount: Int
    /// In a column the tapped row is selected; in a stack it is pushed.
    let isColumn: Bool
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscription

    private var selection: Binding<LedgerRoute?> {
        Binding(read: { flow.path.first }, write: { flow.path = $0.map { [$0] } ?? [] })
    }

    var body: some View {
        Group {
            if isColumn {
                List(selection: selection) { rows }
            } else {
                List { rows }
            }
        }
        .listStyle(.plain)
        // The notice bar floats over the list. Its inset lets the last row scroll
        // up to it; this margin leaves a gap, so the row doesn't look cut off.
        .contentMargins(.bottom, SeddlySpacing.xl, for: .scrollContent)
        .refreshable { await services.runForegroundPass() }
        .accessibilityIdentifier("ledger.list")
    }

    @ViewBuilder
    private var rows: some View {
        let displayed = viewModel.sortedCommitments(visible)
        Section {
            LedgerSummary(commitments: visible)
            if viewModel.isNarrowed { resultsRow(count: displayed.count) }
        }
        .listRowSeparator(.hidden)

        Section {
            ForEach(displayed) { commitment in
                if viewModel.isSelecting { selectableRow(commitment) } else { row(commitment) }
            }
            if viewModel.hasMoreItems {
                Button("Show more") { viewModel.loadNextPage() }
                    .frame(maxWidth: .infinity, minHeight: SeddlySize.target)
                    .onAppear { viewModel.loadNextPage() }
            }
        }

        if hiddenCount > 0 { hiddenSection }
    }

    private func resultsRow(count: Int) -> some View {
        HStack {
            Text("Showing \(count) of \(visible.count)")
                .font(.footnote)
                .foregroundStyle(SeddlyColors.muted)
                .accessibilityIdentifier("ledger.results")
            Spacer()
            Button("Clear filters") { viewModel.clearFilters() }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SeddlyColors.accentText)
                .buttonStyle(.borderless)
                .frame(minHeight: SeddlySize.target)
        }
    }

    private var hiddenSection: some View {
        Section {
            VStack(alignment: .leading, spacing: SeddlySpacing.xs) {
                HiddenHistoryText(count: hiddenCount)
                Button("See plans") { flow.sheet = .plans }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SeddlyColors.accentText)
                    .buttonStyle(.borderless)
                    .frame(minHeight: SeddlySize.target)
            }
            .accessibilityIdentifier("ledger.hiddenItems")
        }
    }

    private func selectableRow(_ commitment: LocalCommitment) -> some View {
        let isSelected = viewModel.isSelected(commitment)
        return Button {
            viewModel.toggleSelection(for: commitment)
        } label: {
            HStack(spacing: SeddlySpacing.lg) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? SeddlyColors.accentText : SeddlyColors.muted)
                    .accessibilityHidden(true)
                CommitmentCardView(commitment: commitment)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func row(_ commitment: LocalCommitment) -> some View {
        let isSelected = isColumn && flow.path.first == .commitment(commitment)
        return NavigationLink(value: LedgerRoute.commitment(commitment)) {
            CommitmentCardView(commitment: commitment, isSelected: isSelected)
        }
        .swipeActions(edge: .leading) {
            Button { fulfill(commitment) } label: { Label("Fulfilled", systemImage: "checkmark") }
                .tint(SwipeTint.fulfilled)
        }
        .swipeActions(edge: .trailing) {
            Button { dismiss(commitment) } label: { Label("Dismiss", systemImage: "xmark") }
                .tint(SwipeTint.dismiss)
            if commitment.isSnoozed {
                Button { viewModel.snooze(commitment, until: nil) } label: { Label("Wake", systemImage: "bell") }
                    .tint(Color.accentColor)
            } else {
                Button { flow.snoozing = commitment } label: { Label("Snooze", systemImage: "moon.zzz") }
                    .tint(Color.accentColor)
            }
        }
        .contextMenu {
            Button { fulfill(commitment) } label: { Label("Mark as fulfilled", systemImage: "checkmark") }
            Button { flow.snoozing = commitment } label: { Label("Snooze", systemImage: "moon.zzz") }
            Button { dismiss(commitment) } label: { Label("Dismiss", systemImage: "xmark") }
        }
    }

    /// Swipe buttons have white text in both appearances.
    private enum SwipeTint {
        static let fulfilled = Color(BrandColor(light: BrandPalette.fulfilled.light, dark: BrandPalette.fulfilled.light))
        static let dismiss = Color(BrandColor(light: BrandPalette.muted.light, dark: BrandPalette.muted.light))
    }

    private func fulfill(_ commitment: LocalCommitment) {
        HapticsService.success()
        SeddlyMotion.run {
            viewModel.performUndoably(String(localized: "Marked as fulfilled"), on: [commitment]) {
                viewModel.fulfill(commitment)
            }
        }
    }

    private func dismiss(_ commitment: LocalCommitment) {
        HapticsService.tap()
        SeddlyMotion.run {
            viewModel.performUndoably(String(localized: "Dismissed"), on: [commitment]) {
                viewModel.dismiss(commitment)
            }
        }
    }
}

/// Says what the plan's history limit leaves out of a list.
struct HiddenHistoryText: View {
    let count: Int

    var body: some View {
        Text("\(count) older finished commitments are hidden on your plan. They are still on this device and in your exports.")
            .font(.subheadline)
            .foregroundStyle(SeddlyColors.muted)
    }
}

/// "1 overdue · 2 pending", under the title.
private struct LedgerSummary: View {
    let commitments: [LocalCommitment]

    var body: some View {
        let counts = LedgerViewModel.summaryCounts(commitments)
        HStack(spacing: SeddlySpacing.md) {
            Text("\(counts.overdue) overdue")
                .foregroundStyle(counts.overdue > 0 ? SeddlyColors.overdue : SeddlyColors.muted)
            Text(verbatim: "·")
                .accessibilityHidden(true)
            Text("\(counts.pending) pending")
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(SeddlyColors.muted)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ledger.summary")
    }
}

// MARK: - Toolbar

private struct LedgerToolbar: ToolbarContent {
    @Bindable var flow: LedgerFlow
    @Bindable var viewModel: LedgerViewModel
    let isEmpty: Bool
    let onAdd: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if viewModel.isSelecting {
                Button("Done") { viewModel.clearSelection() }
            } else {
                Button(action: onAdd) { Label("Add commitment", systemImage: "plus") }
                    .keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("ledger.add")
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            if !isEmpty { menu }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !isEmpty { filterButton }
        }
    }

    private var menu: some View {
        Menu {
            Button {
                viewModel.isSelecting = true
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Picker("Sort by", selection: $viewModel.sortOrder) {
                ForEach(LedgerViewModel.SortOrder.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Picker("Snoozed items", selection: $viewModel.snoozeVisibility) {
                ForEach(LedgerViewModel.SnoozeVisibility.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: {
            Label("Sort and select", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("ledger.menu")
    }

    private var filterButton: some View {
        Button {
            flow.sheet = .filter
        } label: {
            Label("Filters", systemImage: viewModel.hasActiveFilters
                ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityValue(viewModel.hasActiveFilters ? Text("\(viewModel.activeFilterCount) active") : Text(verbatim: ""))
        .accessibilityIdentifier("ledger.filter")
    }
}

/// ⌘F puts the cursor in the search field. It needs iOS 18 to move the focus.
private struct SearchShortcut: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.modifier(FocusingSearchShortcut())
        } else {
            content
        }
    }
}

@available(iOS 18, *)
private struct FocusingSearchShortcut: ViewModifier {
    @FocusState private var isSearching: Bool

    func body(content: Content) -> some View {
        content
            .searchFocused($isSearching)
            .background {
                // Invisible, but listed when ⌘ is held on a hardware keyboard.
                Button("Search") { isSearching = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
    }
}

#Preview {
    LedgerView().previewServices()
}
