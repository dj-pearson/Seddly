import Foundation
import Observation

@MainActor
@Observable
final class LedgerViewModel {
    private static let sortOrderKey = "ledger_sortOrder"
    private static let filterStatusKey = "ledger_filterStatus"
    private static let filterCategoryKey = "ledger_filterCategory"

    var sortOrder: SortOrder = .deadline {
        didSet {
            UserDefaults.standard.set(sortOrder.rawValue, forKey: Self.sortOrderKey)
            cachedSortKey = nil
        }
    }
    var filterStatus: CommitmentStatus? {
        didSet {
            UserDefaults.standard.set(filterStatus?.rawValue, forKey: Self.filterStatusKey)
            cachedSortKey = nil
        }
    }
    var filterEntityName: String? { didSet { cachedSortKey = nil } }
    var filterHasDeadlineOnly = false { didSet { cachedSortKey = nil } }
    var filterDateStart: Date? { didSet { cachedSortKey = nil } }
    var filterDateEnd: Date? { didSet { cachedSortKey = nil } }
    var filterCategory: CommitmentCategory? {
        didSet {
            UserDefaults.standard.set(filterCategory?.rawValue, forKey: Self.filterCategoryKey)
            cachedSortKey = nil
        }
    }
    var filterAmountMin: Decimal? { didSet { cachedSortKey = nil } }
    var filterAmountMax: Decimal? { didSet { cachedSortKey = nil } }
    /// Controls whether snoozed commitments are hidden (default),
    /// shown exclusively, or included alongside the rest of the ledger.
    var snoozeVisibility: SnoozeVisibility = .hideSnoozed {
        didSet { cachedSortKey = nil }
    }
    var searchText = "" { didSet { cachedSortKey = nil } }

    enum SnoozeVisibility: String, CaseIterable, Hashable {
        case hideSnoozed, snoozedOnly, showAll

        var label: String {
            switch self {
            case .hideSnoozed: String(localized: "Hide snoozed")
            case .snoozedOnly: String(localized: "Snoozed only")
            case .showAll: String(localized: "Show all")
            }
        }
    }

    // MARK: - Filter/sort memoization
    /// Caches the last filter+sort result so repeated renders with identical inputs
    /// skip the O(n) filter/sort/search pipeline. Invalidated whenever any filter,
    /// sort, search, pagination, or input-identity signal changes.
    @ObservationIgnored private var cachedSortKey: Int?
    @ObservationIgnored private var cachedSortResult: [LocalCommitment] = []

    init() {
        if let savedSort = UserDefaults.standard.string(forKey: Self.sortOrderKey),
           let sort = SortOrder(rawValue: savedSort) {
            sortOrder = sort
        }
        if let savedStatus = UserDefaults.standard.string(forKey: Self.filterStatusKey),
           let status = CommitmentStatus(rawValue: savedStatus) {
            filterStatus = status
        }
        if let savedCategory = UserDefaults.standard.string(forKey: Self.filterCategoryKey),
           let category = CommitmentCategory(rawValue: savedCategory) {
            filterCategory = category
        }
    }

    // MARK: - Pagination

    static let pageSize = 50
    var displayedCount = 50
    var isLoadingMore = false
    var hasMoreItems = false

    func loadNextPage() {
        guard hasMoreItems, !isLoadingMore else { return }
        isLoadingMore = true
        displayedCount += Self.pageSize
        cachedSortKey = nil
        isLoadingMore = false
    }

    func resetPagination() {
        displayedCount = Self.pageSize
        isLoadingMore = false
        hasMoreItems = false
        cachedSortKey = nil
    }

    var hasActiveFilters: Bool { activeFilterCount > 0 }

    var isNarrowed: Bool { hasActiveFilters || !searchText.isEmpty }

    func clearFilters() {
        filterStatus = nil
        filterEntityName = nil
        filterHasDeadlineOnly = false
        filterDateStart = nil
        filterDateEnd = nil
        filterCategory = nil
        filterAmountMin = nil
        filterAmountMax = nil
        searchText = ""
    }

    /// Count of filters currently applied (excluding freeform search).
    var activeFilterCount: Int {
        var count = 0
        if filterStatus != nil { count += 1 }
        if filterEntityName != nil { count += 1 }
        if filterHasDeadlineOnly { count += 1 }
        if filterDateStart != nil || filterDateEnd != nil { count += 1 }
        if filterCategory != nil { count += 1 }
        if filterAmountMin != nil || filterAmountMax != nil { count += 1 }
        return count
    }

    /// Raw values are stored in the user's settings; `label` is shown.
    enum SortOrder: String, CaseIterable {
        case deadline = "Deadline"
        case entity = "Entity"
        case dateAdded = "Date Added"
        case status = "Status"

        var label: String {
            switch self {
            case .deadline: String(localized: "Deadline")
            case .entity: String(localized: "Name")
            case .dateAdded: String(localized: "Date added")
            case .status: String(localized: "Status")
            }
        }
    }

    /// Builds a hash of inputs that affect sort/filter output. Used to short-circuit
    /// repeated calls during SwiftUI re-renders when nothing relevant has changed.
    private func computeSortKey(for commitments: [LocalCommitment]) -> Int {
        var hasher = Hasher()
        hasher.combine(commitments.count)
        for commitment in commitments {
            hasher.combine(commitment.id)
            hasher.combine(commitment.updatedAt)
            hasher.combine(commitment.statusRaw)
            hasher.combine(commitment.snoozedUntil)
        }
        hasher.combine(sortOrder)
        hasher.combine(filterStatus)
        hasher.combine(filterEntityName)
        hasher.combine(filterHasDeadlineOnly)
        hasher.combine(filterDateStart)
        hasher.combine(filterDateEnd)
        hasher.combine(filterCategory)
        hasher.combine(filterAmountMin)
        hasher.combine(filterAmountMax)
        hasher.combine(searchText)
        hasher.combine(snoozeVisibility)
        hasher.combine(displayedCount)
        return hasher.finalize()
    }

    func sortedCommitments(_ commitments: [LocalCommitment]) -> [LocalCommitment] {
        let key = computeSortKey(for: commitments)
        if cachedSortKey == key { return cachedSortResult }

        var filtered = commitments

        // Snooze visibility (applied before other filters so the count
        // reported by activeFilterCount stays meaningful).
        switch snoozeVisibility {
        case .hideSnoozed:
            filtered = filtered.filter { !$0.isSnoozed }
        case .snoozedOnly:
            filtered = filtered.filter { $0.isSnoozed }
        case .showAll:
            break
        }

        // Status filter
        if let filterStatus {
            filtered = filtered.filter { ($0.isOverdue ? .overdue : $0.status) == filterStatus }
        }

        // Entity filter
        if let filterEntityName {
            filtered = filtered.filter { $0.entityName == filterEntityName }
        }

        // Deadline filter
        if filterHasDeadlineOnly {
            filtered = filtered.filter { $0.deadline != nil }
        }

        // Category filter
        if let filterCategory {
            filtered = filtered.filter { $0.category == filterCategory }
        }

        // Amount filter
        if let minimum = filterAmountMin {
            filtered = filtered.filter { ($0.dollarAmount ?? -1) >= minimum }
        }
        if let maximum = filterAmountMax {
            filtered = filtered.filter { $0.dollarAmount.map { $0 <= maximum } ?? false }
        }

        // Date range filter
        if let start = filterDateStart {
            let start = Calendar.current.startOfDay(for: start)
            filtered = filtered.filter { $0.createdAt >= start }
        }
        if let end = filterDateEnd {
            let end = DeadlineRules.overdueInstant(for: end)
            filtered = filtered.filter { $0.createdAt < end }
        }

        // Search
        if !searchText.isEmpty {
            filtered = filtered.filter { commitment in
                [commitment.summary, commitment.entityName, commitment.fullText]
                    .contains { $0.localizedStandardContains(searchText) }
            }
        }

        let sorted: [LocalCommitment]
        switch sortOrder {
        case .deadline:
            sorted = filtered.sorted {
                ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture)
            }
        case .entity:
            sorted = filtered.sorted { $0.entityName.localizedStandardCompare($1.entityName) == .orderedAscending }
        case .dateAdded:
            sorted = filtered.sorted { $0.createdAt > $1.createdAt }
        case .status:
            let statusPriority: [CommitmentStatus: Int] = [
                .overdue: 0, .pending: 1, .disputed: 2, .fulfilled: 3, .dismissed: 4
            ]
            sorted = filtered.sorted {
                (statusPriority[$0.status] ?? 5) < (statusPriority[$1.status] ?? 5)
            }
        }

        // Apply pagination
        // This runs while the view is drawn, so only a real change may be published.
        let hasMore = sorted.count > displayedCount
        if hasMore != hasMoreItems { hasMoreItems = hasMore }
        let paged = Array(sorted.prefix(displayedCount))

        cachedSortKey = key
        cachedSortResult = paged
        return paged
    }

    /// What the plan shows. See `HistoryRules`.
    static func shownHistory(_ commitments: [LocalCommitment], tier: SubscriptionTier) -> [LocalCommitment] {
        commitments.filter { HistoryRules.isShown(status: $0.status, createdAt: $0.createdAt, tier: tier) }
    }

    /// The "1 overdue · 2 pending" under the title: open commitments that are
    /// awake and accepted. Items still waiting for review aren't promises yet;
    /// the review notice counts those.
    static func summaryCounts(_ commitments: [LocalCommitment]) -> (overdue: Int, pending: Int) {
        let open = commitments.filter { $0.isOpen && !$0.isSnoozed && !$0.needsAIProcessing }
        let overdue = open.filter(\.isOverdue).count
        return (overdue, open.count - overdue)
    }

    @ObservationIgnored private let store = CommitmentStore.shared

    func fulfill(_ commitment: LocalCommitment) {
        if commitment.source == .auto { ClassifierFeedbackService.recordAutoDetection() }
        finish([commitment], as: .fulfilled)
    }

    func dismiss(_ commitment: LocalCommitment) {
        // Dismissing a detected item means that it was not a promise.
        if commitment.source == .auto { ClassifierFeedbackService.recordDismissal() }
        finish([commitment], as: .dismissed)
    }

    /// Reopening needs a slot in the plan. See `CommitmentStore.setStatus`.
    func setStatus(_ status: CommitmentStatus, for commitments: [LocalCommitment]) throws {
        try store.setStatus(status, for: commitments)
        cachedSortKey = nil
    }

    private func finish(_ commitments: [LocalCommitment], as status: CommitmentStatus) {
        store.finish(commitments, as: status)
        cachedSortKey = nil
    }

    // MARK: - Snooze

    /// Hides the commitment for some days. Its deadline stays.
    func snooze(_ commitment: LocalCommitment, days: Int) {
        snooze(commitment, until: Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now)
    }

    func snooze(_ commitment: LocalCommitment, until date: Date?) {
        store.snooze(commitment, until: date)
        cachedSortKey = nil
    }

    // MARK: - Bulk Edit

    var isSelecting = false
    var selectedCommitments: Set<UUID> = []

    func toggleSelection(for commitment: LocalCommitment) {
        if selectedCommitments.contains(commitment.id) {
            selectedCommitments.remove(commitment.id)
        } else {
            selectedCommitments.insert(commitment.id)
        }
    }

    func isSelected(_ commitment: LocalCommitment) -> Bool {
        selectedCommitments.contains(commitment.id)
    }

    func selectAll(_ commitments: [LocalCommitment]) {
        selectedCommitments = Set(commitments.map(\.id))
    }

    func clearSelection() {
        selectedCommitments.removeAll()
        isSelecting = false
    }

    func selected(in commitments: [LocalCommitment]) -> [LocalCommitment] {
        commitments.filter { selectedCommitments.contains($0.id) }
    }

    func finishSelected(in commitments: [LocalCommitment], as status: CommitmentStatus) {
        finish(selected(in: commitments), as: status)
        clearSelection()
    }

    func bulkUpdateCategory(_ category: CommitmentCategory, in commitments: [LocalCommitment]) {
        store.update(selected(in: commitments)) { $0.category = category }
        cachedSortKey = nil
        clearSelection()
    }

    // MARK: - Undo

    /// Puts items back the way they were before a change.
    struct Undo {
        fileprivate struct Before {
            let commitment: LocalCommitment
            let status: CommitmentStatus
            let category: CommitmentCategory
            let needsReview: Bool
            let isHeldByPlan: Bool
        }

        let id = UUID()
        let message: String
        fileprivate let before: [Before]
    }

    /// Set after a change, until it is undone or replaced by the next one.
    private(set) var undo: Undo?

    /// The window's undo manager, so that shaking the device or pressing ⌘Z
    /// undoes the last change too. The view sets it.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// Runs `change` on `commitments` and offers to undo it.
    func performUndoably(_ message: String, on commitments: [LocalCommitment], change: () throws -> Void) rethrows {
        guard !commitments.isEmpty else { return }
        let before = commitments.map {
            Undo.Before(
                commitment: $0, status: $0.status, category: $0.category,
                needsReview: $0.needsAIProcessing, isHeldByPlan: $0.isHeldByPlan
            )
        }
        try change()
        let undo = Undo(message: message, before: before)
        self.undo = undo
        // Only the last change can be undone, as with the bar.
        undoManager?.removeAllActions(withTarget: self)
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(undo) }
        }
        undoManager?.setActionName(message)
    }

    func performUndo() {
        guard let undo else { return }
        undoManager?.removeAllActions(withTarget: self)
        restore(undo)
    }

    private func restore(_ undo: Undo) {
        for item in undo.before where item.commitment.modelContext != nil {
            store.update(item.commitment) {
                $0.status = item.status
                $0.category = item.category
                $0.needsAIProcessing = item.needsReview
                $0.isHeldByPlan = item.isHeldByPlan
            }
        }
        cachedSortKey = nil
        if self.undo?.id == undo.id { self.undo = nil }
    }

    /// Hides the bar. Shake and ⌘Z can still undo the change.
    func forgetUndo() { undo = nil }
}
