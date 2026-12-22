import SwiftUI
import SwiftData

struct LedgerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppServices.self) private var services
    @Environment(SubscriptionService.self) private var subscriptionService
    /// Capped, so a very long history doesn't slow down every redraw.
    @Query private var commitments: [LocalCommitment]
    @State private var viewModel = LedgerViewModel()
    @State private var showingManualEntry = false
    @State private var showingFilter = false
    @State private var showingUpgrade = false
    @State private var showingReviewQueue = false
    @AppStorage(AppGroupDefaults.Key.autoAnalyze, store: AppGroupDefaults.store) private var autoAnalyze = false
    @State private var path: [LocalCommitment] = []
    @State private var showingBulkAction = false
    @State private var showingDismissConfirm = false
    @State private var showingFulfillConfirm = false
    @State private var pendingSwipeCommitment: LocalCommitment?
    // Snooze state
    @State private var pendingSnoozeCommitment: LocalCommitment?
    @State private var showingSnoozeMenu = false
    @State private var itemInAIReview: ProcessingQueue?
    @State private var errorMessage: String?
    @State private var pasted: PastedText?
    @State private var undoState: UndoState?
    @State private var undoDismissTask: Task<Void, Never>?

    init() {
        var descriptor = FetchDescriptor<LocalCommitment>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = LedgerViewModel.fetchCeiling
        _commitments = Query(descriptor, animation: .default)
    }

    private var networkMonitor: NetworkMonitorService { NetworkMonitorService.shared }

    private var visibleCommitments: [LocalCommitment] {
        viewModel.applyHistoryLimit(Array(commitments), tier: subscriptionService.currentTier)
    }

    private var activeCommitments: [LocalCommitment] {
        visibleCommitments.filter { $0.status != .dismissed && $0.status != .fulfilled }
    }

    @Query(
        filter: #Predicate<ProcessingQueue> { $0.processingStatusRaw == "awaitingReview" },
        sort: \ProcessingQueue.createdAt
    )
    private var awaitingAIReview: [ProcessingQueue]

    private var reviewQueueItems: [LocalCommitment] {
        commitments.filter(\.needsAIProcessing)
    }

    /// Items that stopped with a reason, listed in the review queue.
    @Query(
        filter: #Predicate<ProcessingQueue> { $0.processingStatusRaw == "pending" && $0.failureReasonRaw != nil }
    )
    private var stoppedItems: [ProcessingQueue]

    private var reviewCount: Int { reviewQueueItems.count + stoppedItems.count }

    @State private var showingBackfill = false
    @AppStorage("showBackfillReviewBanner", store: AppGroupDefaults.store) private var showBackfillReviewBanner = false

    var body: some View {
        // In parts, because the compiler can't check one long chain in time.
        NavigationStack(path: $path) {
            withHandlers(withSheets(withDialogs(withOverlays(content))))
        }
    }

    private var content: some View {
        Group {
            if visibleCommitments.isEmpty {
                EmptyLedgerView(
                    onAddManually: { showingManualEntry = true },
                    onScanScreenshots: { showingBackfill = true }
                )
            } else {
                commitmentList
            }
        }
        .navigationTitle("Seddly")
        .toolbar { toolbarContent }
        .searchable(text: $viewModel.searchText, prompt: "Search commitments")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if viewModel.isSelecting {
                Button("Done") {
                    viewModel.clearSelection()
                }
            } else {
                Button {
                    if subscriptionService.currentTier == .free &&
                        activeCommitments.count >= AppConstants.maxFreeCommitments {
                        showingUpgrade = true
                    } else {
                        showingManualEntry = true
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add commitment")
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            // The system button, so iOS doesn't have to ask whether the
            // app may read the clipboard.
            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in pasted = strings.first.map(PastedText.init) }
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            if !visibleCommitments.isEmpty {
                Button(viewModel.isSelecting ? "Cancel" : "Select") {
                    UISelectionFeedbackGenerator().selectionChanged()
                    if viewModel.isSelecting {
                        viewModel.clearSelection()
                    } else {
                        viewModel.isSelecting = true
                    }
                }
            }
        }
        ToolbarItemGroup(placement: .topBarLeading) {
            Menu {
                Picker("Sort", selection: $viewModel.sortOrder) {
                    ForEach(LedgerViewModel.SortOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                Divider()
                // Let users reveal snoozed commitments or see
                // only snoozed ones without leaving the Ledger.
                Picker("Snoozed", selection: $viewModel.snoozeVisibility) {
                    ForEach(LedgerViewModel.SnoozeVisibility.allCases, id: \.self) { vis in
                        Text(vis.rawValue).tag(vis)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }

            // Filter button with active-count badge so users see
            // at a glance how many filters are narrowing their ledger.
            Button {
                showingFilter.toggle()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: viewModel.hasActiveFilters
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                    if viewModel.activeFilterCount > 0 {
                        Text("\(viewModel.activeFilterCount)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 14, minHeight: 14)
                            .background(Color.accentColor)
                            .clipShape(Capsule())
                            .offset(x: 6, y: -6)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityLabel(
                viewModel.activeFilterCount > 0
                ? "Filters, \(viewModel.activeFilterCount) active"
                : "Filters"
            )
        }
    }

    private func withOverlays(_ view: some View) -> some View {
        view
            .overlay(alignment: .top) {
                if !networkMonitor.isConnected {
                    offlineBanner
                }
            }
            .overlay(alignment: .top) {
                if services.processing.isRunning && networkMonitor.isConnected {
                    processingBanner
                }
            }
            .overlay(alignment: .top) {
                if showBackfillReviewBanner {
                    backfillReviewBanner
                }
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    if !awaitingAIReview.isEmpty && !autoAnalyze {
                        aiReviewBanner
                    }
                    if reviewCount > 0 {
                        reviewQueueBanner
                    }
                    if subscriptionService.currentTier == .free && activeCommitments.count >= AppConstants.maxFreeCommitments {
                        upgradeBanner
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if viewModel.isSelecting && !viewModel.selectedCommitments.isEmpty {
                    bulkActionBar
                }
            }
            .overlay(alignment: .bottom) {
                if undoState != nil {
                    undoToast
                }
            }
    }

    private func withDialogs(_ view: some View) -> some View {
        view
            .confirmationDialog("Bulk Action", isPresented: $showingBulkAction) {
                Menu("Set Status") {
                    ForEach(CommitmentStatus.allCases) { status in
                        Button(status.label) {
                            performBulkWithUndo(status: status)
                        }
                    }
                }
                Menu("Set Category") {
                    ForEach(CommitmentCategory.allCases) { category in
                        Button(category.label) {
                            viewModel.bulkUpdateCategory(category, in: visibleCommitments)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Dismiss Commitment?", isPresented: $showingDismissConfirm) {
                Button("Dismiss", role: .destructive) {
                    if let commitment = pendingSwipeCommitment {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        performWithUndo(commitment: commitment, newStatus: .dismissed)
                    }
                    pendingSwipeCommitment = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingSwipeCommitment = nil
                }
            } message: {
                if let commitment = pendingSwipeCommitment {
                    Text("\"\(commitment.summary)\" will be dismissed. You can undo this action for 5 seconds.")
                }
            }
            .alert("Mark as Fulfilled?", isPresented: $showingFulfillConfirm) {
                Button("Fulfill") {
                    if let commitment = pendingSwipeCommitment {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        performWithUndo(commitment: commitment, newStatus: .fulfilled)
                    }
                    pendingSwipeCommitment = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingSwipeCommitment = nil
                }
            } message: {
                if let commitment = pendingSwipeCommitment {
                    Text("\"\(commitment.summary)\" will be marked as fulfilled. You can undo this action for 5 seconds.")
                }
            }
            // Snooze preset picker
            .confirmationDialog(
                "Snooze commitment",
                isPresented: $showingSnoozeMenu,
                titleVisibility: .visible,
                presenting: pendingSnoozeCommitment
            ) { commitment in
                Button("1 day") {
                    viewModel.snooze(commitment, days: 1)
                    HapticsService.tap()
                    pendingSnoozeCommitment = nil
                }
                Button("3 days") {
                    viewModel.snooze(commitment, days: 3)
                    HapticsService.tap()
                    pendingSnoozeCommitment = nil
                }
                Button("7 days") {
                    viewModel.snooze(commitment, days: 7)
                    HapticsService.tap()
                    pendingSnoozeCommitment = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingSnoozeCommitment = nil
                }
            } message: { commitment in
                Text("Hide \"\(commitment.summary)\" from the active ledger. The deadline and reminders stay on the original date.")
            }
    }

    private func withSheets(_ view: some View) -> some View {
        view
            .sheet(item: $itemInAIReview) { item in
                AITextReviewView(
                    extractedText: item.extractedText ?? "",
                    onApprove: { finishAIReview(item, approvedText: item.extractedText) },
                    onEdit: { finishAIReview(item, approvedText: $0) },
                    onSkip: { finishAIReview(item, approvedText: nil) }
                )
            }
            .alert("Something went wrong", isPresented: Binding(
                read: { errorMessage != nil }, write: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(item: $pasted) { ClipboardCommitmentView(text: $0.text) }
            .sheet(isPresented: $showingManualEntry) {
                ManualEntryView()
            }
            .sheet(isPresented: $showingFilter) {
                FilterView(
                    selectedStatus: $viewModel.filterStatus,
                    selectedEntityName: $viewModel.filterEntityName,
                    hasDeadlineOnly: $viewModel.filterHasDeadlineOnly,
                    dateRangeStart: $viewModel.filterDateStart,
                    dateRangeEnd: $viewModel.filterDateEnd,
                    selectedCategory: $viewModel.filterCategory,
                    amountMin: $viewModel.filterAmountMin,
                    amountMax: $viewModel.filterAmountMax
                )
                .presentationDetents([.large])
            }
            .sheet(isPresented: $showingUpgrade) {
                NavigationStack {
                    SubscriptionView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showingUpgrade = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showingReviewQueue) {
                ReviewQueueView()
            }
            .sheet(isPresented: $showingBackfill) {
                NavigationStack {
                    BackfillView {
                        showingBackfill = false
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showingBackfill = false }
                        }
                    }
                }
            }
    }

    private func withHandlers(_ view: some View) -> some View {
        view
            .onChange(of: scenePhase) { _, phase in
                // Clears the "New" badges the next time the app is opened.
                if phase == .background { AppGroupDefaults.store.set(Date.now, forKey: "lastViewedDate") }
            }
            .onChange(of: services.links.commitment, initial: true) { _, target in
                guard let target else { return }
                path = [target]
                services.links.commitment = nil
            }
            .onChange(of: services.links.showsReviewQueue, initial: true) { _, isRequested in
                guard isRequested else { return }
                showingReviewQueue = true
                services.links.showsReviewQueue = false
            }
            .onChange(of: services.links.showsSubscription, initial: true) { _, isRequested in
                guard isRequested else { return }
                showingUpgrade = true
                services.links.showsSubscription = false
            }
            .task(id: services.foundCount) {
                guard services.foundCount > 0 else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { withAnimation { services.clearFoundCount() } }
            }
    }

    // MARK: - Hero header stats

    private var headerPendingCount: Int {
        visibleCommitments.filter { $0.isOpen }.count
    }

    private var headerWeeklyStats: (fulfilled: Int, total: Int, weekly: [Int]) {
        let cal = Calendar.current
        guard let weekStart = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: .now)) else {
            return (0, 0, Array(repeating: 0, count: 7))
        }
        var daily = Array(repeating: 0, count: 7)
        var fulfilled = 0
        var total = 0
        for commitment in visibleCommitments where commitment.updatedAt >= weekStart {
            total += 1
            guard commitment.status == .fulfilled else { continue }
            fulfilled += 1
            let day = cal.dateComponents([.day], from: weekStart, to: commitment.updatedAt).day ?? 0
            if daily.indices.contains(day) { daily[day] += 1 }
        }
        return (fulfilled, total, daily)
    }

    private var headerStreakDays: Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        var streak = 0
        for offset in 0..<60 {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { break }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            let anyFulfilled = visibleCommitments.contains { $0.status == .fulfilled && $0.updatedAt >= day && $0.updatedAt < next }
            if anyFulfilled { streak += 1 } else if offset > 0 { break } else { /* today empty: keep checking backwards */ }
        }
        return streak
    }

    private var ledgerHeroHeader: some View {
        let stats = headerWeeklyStats
        return LedgerHeaderView(
            pendingCount: headerPendingCount,
            fulfilledThisWeek: stats.fulfilled,
            totalThisWeek: stats.total,
            streakDays: headerStreakDays,
            weekly: stats.weekly
        )
        .padding(.horizontal)
        .padding(.top, SeddlySpacing.md)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var commitmentList: some View {
        // Resolve the displayed set once per render so both the results-count
        // header and the ForEach below share the same slice without recomputing
        // (memoization in LedgerViewModel short-circuits repeat calls anyway).
        let displayed = viewModel.sortedCommitments(visibleCommitments)
        let showingResultsLine = !viewModel.searchText.isEmpty || viewModel.activeFilterCount > 0
        let hasZeroResultsButDataExists = displayed.isEmpty && !visibleCommitments.isEmpty

        return List {
            Section {
                ledgerHeroHeader
            }

            if showingResultsLine {
                Section {
                    HStack(spacing: 6) {
                        Text("Showing \(displayed.count) of \(visibleCommitments.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if hasZeroResultsButDataExists {
                            Spacer()
                            Button("Clear filters") {
                                clearAllFilters()
                            }
                            .font(.caption2.weight(.semibold))
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Showing \(displayed.count) of \(visibleCommitments.count) commitments")
                }
                .listRowBackground(Color.clear)
            }

            if services.foundCount > 0 {
                Section {
                    HStack {
                        Image(systemName: "sparkles")
                            .foregroundStyle(SeddlyColors.accentText)
                        Text("\(services.foundCount) new commitment\(services.foundCount == 1 ? "" : "s") detected")
                            .font(.subheadline)
                            .foregroundStyle(SeddlyColors.accentText)
                    }
                }
            }

            ForEach(displayed) { commitment in
                if viewModel.isSelecting {
                    Button {
                        viewModel.toggleSelection(for: commitment)
                    } label: {
                        HStack(spacing: SeddlySpacing.lg) {
                            Image(systemName: viewModel.isSelected(commitment) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(viewModel.isSelected(commitment) ? SeddlyColors.accentText : Color.secondary)
                            CommitmentCardView(commitment: commitment)
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityHint(viewModel.isSelected(commitment) ? "Double-tap to deselect" : "Double-tap to select for bulk action")
                } else {
                    NavigationLink(value: commitment) {
                        CommitmentCardView(commitment: commitment)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            pendingSwipeCommitment = commitment
                            showingDismissConfirm = true
                        } label: {
                            Label("Dismiss", systemImage: "xmark")
                        }
                        // Full-swipe snooze (3 days) on the trailing
                        // edge as a secondary action. Tap to get preset menu.
                        Button {
                            pendingSnoozeCommitment = commitment
                            showingSnoozeMenu = true
                        } label: {
                            Label("Snooze", systemImage: "bell.slash")
                        }
                        .tint(.orange)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            pendingSwipeCommitment = commitment
                            showingFulfillConfirm = true
                        } label: {
                            Label("Fulfilled", systemImage: "checkmark")
                        }
                        .tint(.green)
                    }
                    .accessibilityHint("Swipe right to mark fulfilled, swipe left to dismiss or snooze")
                }
            }

            if viewModel.isSelecting {
                Section {
                    HStack {
                        Button("Select All") {
                            viewModel.selectAll(viewModel.sortedCommitments(visibleCommitments))
                        }
                        .font(.caption)
                        Spacer()
                        Text("\(viewModel.selectedCommitments.count) selected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if viewModel.hasMoreItems {
                Section {
                    HStack {
                        Spacer()
                        if viewModel.isLoadingMore {
                            ProgressView()
                        } else {
                            Button("Load More") {
                                viewModel.loadNextPage()
                            }
                            .font(.subheadline)
                        }
                        Spacer()
                    }
                    .onAppear {
                        viewModel.loadNextPage()
                    }
                }
            }
        }
        .refreshable {
            await refreshLedger()
        }
        .navigationDestination(for: LocalCommitment.self) { commitment in
            CommitmentDetailView(commitment: commitment)
        }
    }

    /// Reset all filters and the search field in one tap from the
    /// zero-results affordance.
    private func clearAllFilters() {
        viewModel.filterStatus = nil
        viewModel.filterEntityName = nil
        viewModel.filterHasDeadlineOnly = false
        viewModel.filterDateStart = nil
        viewModel.filterDateEnd = nil
        viewModel.filterCategory = nil
        viewModel.filterAmountMin = nil
        viewModel.filterAmountMax = nil
        viewModel.searchText = ""
    }

    private func refreshLedger() async {
        await services.runForegroundPass()
        HapticsService.success()
    }

    private var backfillReviewBanner: some View {
        Button {
            showBackfillReviewBanner = false
        } label: {
            HStack {
                Image(systemName: "checklist")
                    .foregroundStyle(SeddlyColors.accentText)
                Text("Review your commitments — tap any to edit or dismiss")
                    .font(.caption)
                Spacer()
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.top, 4)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // Extracted to LedgerBannerViews for #Preview + reuse.
    private var offlineBanner: some View {
        LedgerOfflineBanner()
            .animation(.easeInOut, value: networkMonitor.isConnected)
    }

    private var processingBanner: some View { LedgerProcessingBanner() }

    private var aiReviewBanner: some View {
        Button {
            presentNextAIReview()
        } label: {
            HStack {
                Image(systemName: "eye.trianglebadge.exclamationmark")
                    .foregroundStyle(.blue)
                Text("\(awaitingAIReview.count) screenshot\(awaitingAIReview.count == 1 ? "" : "s") ready for AI analysis — review before sending")
                    .font(.caption)
                Spacer()
                Text("Review")
                    .font(.caption)
                    .fontWeight(.semibold)
            }
            .padding()
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    private func presentNextAIReview() {
        itemInAIReview = awaitingAIReview.first
    }

    /// - Parameter approvedText: what may be sent, or nil to keep it here.
    private func finishAIReview(_ item: ProcessingQueue, approvedText: String?) {
        itemInAIReview = nil
        do {
            if let approvedText {
                try services.processing.approve(item, text: approvedText, in: modelContext)
                Task { await services.processQueue() }
            } else {
                try services.processing.keepOnDevice(item, in: modelContext)
            }
        } catch {
            errorMessage = "Your choice wasn't saved: \(error.localizedDescription) Try again."
        }
    }

    private var reviewQueueBanner: some View {
        Button {
            showingReviewQueue = true
        } label: {
            HStack {
                Image(systemName: "eye.circle.fill")
                    .foregroundStyle(.yellow)
                Text("\(reviewCount) item\(reviewCount == 1 ? "" : "s") to review")
                    .font(.caption)
                Spacer()
                Text("Review")
                    .font(.caption)
                    .fontWeight(.semibold)
            }
            .padding()
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    private var bulkActionBar: some View {
        HStack(spacing: 16) {
            Button {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                viewModel.bulkUpdateStatus(.fulfilled, in: visibleCommitments)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "checkmark.circle")
                    Text("Fulfill").font(.caption2)
                }
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.bulkUpdateStatus(.dismissed, in: visibleCommitments)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "xmark.circle")
                    Text("Dismiss").font(.caption2)
                }
            }

            Button {
                showingBulkAction = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "ellipsis.circle")
                    Text("More").font(.caption2)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: SeddlyRadius.large))
        .padding(.horizontal)
        .padding(.bottom)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bulk actions for \(viewModel.selectedCommitments.count) selected items")
    }

    private var totalActiveCount: Int {
        commitments.filter { $0.status != .dismissed && $0.status != .fulfilled }.count
    }

    private var hiddenCount: Int {
        max(0, totalActiveCount - AppConstants.maxFreeCommitments)
    }

    private var upgradeBanner: some View {
        Button {
            showingUpgrade = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(SeddlyColors.accentText)
                    if hiddenCount > 0 {
                        Text("You have \(totalActiveCount) commitments but your free plan allows \(AppConstants.maxFreeCommitments).")
                            .font(.caption)
                            .fontWeight(.medium)
                    } else {
                        Text("Free limit reached (\(AppConstants.maxFreeCommitments)).")
                            .font(.caption)
                            .fontWeight(.medium)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if hiddenCount > 0 {
                    Text("Upgrade to Pro to track all \(totalActiveCount) — \(hiddenCount) commitment\(hiddenCount == 1 ? " is" : "s are") hidden.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Upgrade to Pro for unlimited commitments.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom)
    }

    private struct PastedText: Identifiable {
        let id = UUID()
        let text: String

        init(_ text: String) { self.text = text }
    }

    // MARK: - Undo Support

    private struct UndoState {
        let commitments: [(LocalCommitment, CommitmentStatus)]
        let label: String
    }

    private func performWithUndo(commitment: LocalCommitment, newStatus: CommitmentStatus) {
        let previousStatus = commitment.status
        if newStatus == .fulfilled {
            viewModel.fulfill(commitment)
        } else if newStatus == .dismissed {
            viewModel.dismiss(commitment)
        } else {
            viewModel.setStatus(newStatus, for: [commitment])
        }
        showUndo(
            commitments: [(commitment, previousStatus)],
            label: "\(newStatus.label): \(commitment.summary)"
        )
    }

    private func performBulkWithUndo(status: CommitmentStatus) {
        let affected = visibleCommitments.filter { viewModel.selectedCommitments.contains($0.id) }
        let previousStates = affected.map { ($0, $0.status) }
        viewModel.bulkUpdateStatus(status, in: visibleCommitments)
        showUndo(
            commitments: previousStates,
            label: "Bulk \(status.label) (\(affected.count) items)"
        )
    }

    private func showUndo(commitments: [(LocalCommitment, CommitmentStatus)], label: String) {
        // Cancel any existing undo timer
        undoDismissTask?.cancel()

        withAnimation {
            undoState = UndoState(commitments: commitments, label: label)
        }

        // Auto-dismiss after 5 seconds
        undoDismissTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation { undoState = nil }
        }
    }

    private func performUndo() {
        guard let state = undoState else { return }
        undoDismissTask?.cancel()

        for (commitment, previousStatus) in state.commitments {
            viewModel.setStatus(previousStatus, for: [commitment])
        }

        withAnimation { undoState = nil }
    }

    // Extracted to LedgerBannerViews.
    private var undoToast: some View {
        LedgerUndoToast(
            label: undoState?.label ?? "",
            onUndo: { performUndo() }
        )
    }
}

#Preview {
    LedgerView().previewServices()
}
