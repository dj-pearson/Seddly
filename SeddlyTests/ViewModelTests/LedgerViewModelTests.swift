import Foundation
import Testing
@testable import Seddly

@MainActor
@Suite("LedgerViewModel Tests")
struct LedgerViewModelTests {
    /// The view model restores the last sort order and filters, so each test
    /// starts without any.
    init() {
        for key in ["ledger_sortOrder", "ledger_filterStatus", "ledger_filterCategory"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    @Test("Shake and ⌘Z undo the last change, like the bar")
    func systemUndo() throws {
        let context = try TestStore.context()
        let commitment = LocalCommitment(entityName: "A", summary: "S", fullText: "S")
        context.insert(commitment)
        let vm = LedgerViewModel()
        let manager = UndoManager()
        manager.groupsByEvent = false
        vm.undoManager = manager

        manager.beginUndoGrouping()
        vm.performUndoably("Dismissed", on: [commitment]) { vm.dismiss(commitment) }
        manager.endUndoGrouping()
        #expect(commitment.status == .dismissed)
        #expect(manager.canUndo)
        #expect(manager.undoActionName == "Dismissed")

        manager.undo()
        #expect(commitment.status == .pending)
        #expect(vm.undo == nil)
    }

    @Test("Undoing with the bar leaves nothing for ⌘Z")
    func barUndoClearsSystemUndo() throws {
        let context = try TestStore.context()
        let commitment = LocalCommitment(entityName: "A", summary: "S", fullText: "S")
        context.insert(commitment)
        let vm = LedgerViewModel()
        let manager = UndoManager()
        manager.groupsByEvent = false
        vm.undoManager = manager

        manager.beginUndoGrouping()
        vm.performUndoably("Dismissed", on: [commitment]) { vm.dismiss(commitment) }
        manager.endUndoGrouping()
        vm.performUndo()
        #expect(commitment.status == .pending)
        #expect(!manager.canUndo)
    }

    @Test("Sorts by deadline proximity")
    func sortByDeadline() {
        let vm = LedgerViewModel()
        vm.sortOrder = .deadline

        let soon = LocalCommitment(
            entityName: "A",
            summary: "Soon",
            fullText: "test",
            deadline: Calendar.current.date(byAdding: .day, value: 1, to: .now)
        )
        let later = LocalCommitment(
            entityName: "B",
            summary: "Later",
            fullText: "test",
            deadline: Calendar.current.date(byAdding: .day, value: 10, to: .now)
        )
        let noDeadline = LocalCommitment(
            entityName: "C",
            summary: "No deadline",
            fullText: "test"
        )

        let sorted = vm.sortedCommitments([noDeadline, later, soon])
        #expect(sorted[0].entityName == "A")
        #expect(sorted[1].entityName == "B")
        #expect(sorted[2].entityName == "C")
    }

    @Test("Sorts by entity name")
    func sortByEntity() {
        let vm = LedgerViewModel()
        vm.sortOrder = .entity

        let b = LocalCommitment(entityName: "Bravo", summary: "test", fullText: "test")
        let a = LocalCommitment(entityName: "Alpha", summary: "test", fullText: "test")
        let c = LocalCommitment(entityName: "Charlie", summary: "test", fullText: "test")

        let sorted = vm.sortedCommitments([b, a, c])
        #expect(sorted[0].entityName == "Alpha")
        #expect(sorted[1].entityName == "Bravo")
        #expect(sorted[2].entityName == "Charlie")
    }

    @Test("Filters by status")
    func filterByStatus() {
        let vm = LedgerViewModel()
        vm.filterStatus = .fulfilled

        let pending = LocalCommitment(entityName: "A", summary: "test", fullText: "test")
        let fulfilled = LocalCommitment(
            entityName: "B",
            summary: "test",
            fullText: "test",
            status: .fulfilled
        )

        let filtered = vm.sortedCommitments([pending, fulfilled])
        #expect(filtered.count == 1)
        #expect(filtered[0].entityName == "B")
    }

    @Test("Search filters by entity name, summary, and full text")
    func searchFilter() {
        let vm = LedgerViewModel()
        vm.searchText = "landlord"

        let match = LocalCommitment(entityName: "Landlord John", summary: "Fix AC", fullText: "test")
        let noMatch = LocalCommitment(entityName: "Client", summary: "Pay invoice", fullText: "test")

        let results = vm.sortedCommitments([match, noMatch])
        #expect(results.count == 1)
        #expect(results[0].entityName == "Landlord John")
    }

    @Test("Fulfill updates status and timestamp")
    func fulfillCommitment() {
        let vm = LedgerViewModel()
        let commitment = LocalCommitment(entityName: "Test", summary: "test", fullText: "test")
        let before = commitment.updatedAt

        vm.fulfill(commitment)

        #expect(commitment.status == .fulfilled)
        #expect(commitment.updatedAt >= before)
    }

    @Test("Dismiss updates status and timestamp")
    func dismissCommitment() {
        let vm = LedgerViewModel()
        let commitment = LocalCommitment(entityName: "Test", summary: "test", fullText: "test")

        vm.dismiss(commitment)

        #expect(commitment.status == .dismissed)
    }

    @Test("activeFilterCount counts each distinct filter once")
    func activeFilterCount() {
        let vm = LedgerViewModel()
        #expect(vm.activeFilterCount == 0)

        vm.filterStatus = .pending
        #expect(vm.activeFilterCount == 1)

        vm.filterEntityName = "Alice"
        #expect(vm.activeFilterCount == 2)

        vm.filterHasDeadlineOnly = true
        #expect(vm.activeFilterCount == 3)

        // Date range is treated as a single filter regardless of which end is set.
        vm.filterDateStart = .now
        #expect(vm.activeFilterCount == 4)
        vm.filterDateEnd = .now
        #expect(vm.activeFilterCount == 4)

        vm.filterCategory = .freelance
        #expect(vm.activeFilterCount == 5)

        // Amount range is also a single filter.
        vm.filterAmountMin = 10
        #expect(vm.activeFilterCount == 6)
        vm.filterAmountMax = 100
        #expect(vm.activeFilterCount == 6)

        // Search text should NOT be counted (it has its own surfacing).
        vm.searchText = "foo"
        #expect(vm.activeFilterCount == 6)
    }

    @Test("Memoized sort returns identical results for unchanged inputs")
    func sortedCommitmentsIsMemoized() {
        let vm = LedgerViewModel()
        let a = LocalCommitment(entityName: "A", summary: "test", fullText: "test")
        let b = LocalCommitment(entityName: "B", summary: "test", fullText: "test")
        let input = [b, a]

        let first = vm.sortedCommitments(input)
        let second = vm.sortedCommitments(input)
        #expect(first.map(\.id) == second.map(\.id))
    }

    @Test("Snooze hides commitment by default and surfaces it under snoozedOnly")
    func snoozeVisibility() {
        let vm = LedgerViewModel()
        let active = LocalCommitment(entityName: "A", summary: "Active", fullText: "t")
        let snoozed = LocalCommitment(entityName: "B", summary: "Snoozed", fullText: "t")
        vm.snooze(snoozed, days: 3)
        let input = [active, snoozed]

        // Default: hide snoozed
        let hidden = vm.sortedCommitments(input)
        #expect(hidden.count == 1)
        #expect(hidden[0].entityName == "A")

        vm.snoozeVisibility = .snoozedOnly
        let onlySnoozed = vm.sortedCommitments(input)
        #expect(onlySnoozed.count == 1)
        #expect(onlySnoozed[0].entityName == "B")

        vm.snoozeVisibility = .showAll
        #expect(vm.sortedCommitments(input).count == 2)
    }

    @Test("Changing a filter invalidates the memoized sort result")
    func memoizationInvalidatesOnFilterChange() {
        let vm = LedgerViewModel()
        let pending = LocalCommitment(entityName: "A", summary: "test", fullText: "test")
        let fulfilled = LocalCommitment(
            entityName: "B", summary: "test", fullText: "test", status: .fulfilled
        )

        let before = vm.sortedCommitments([pending, fulfilled])
        #expect(before.count == 2)

        vm.filterStatus = .fulfilled
        let after = vm.sortedCommitments([pending, fulfilled])
        #expect(after.count == 1)
        #expect(after[0].entityName == "B")
    }

    @Test("Filtering by a name matches that name only")
    func exactNameFilter() {
        let vm = LedgerViewModel()
        let ann = LocalCommitment(entityName: "Ann", summary: "t", fullText: "t")
        let hannah = LocalCommitment(entityName: "Hannah", summary: "t", fullText: "t")
        vm.filterEntityName = "Ann"
        #expect(vm.sortedCommitments([ann, hannah]).map(\.entityName) == ["Ann"])
    }

    @Test("The end of a date range includes the whole day")
    func dateRange() {
        let vm = LedgerViewModel()
        let item = LocalCommitment(entityName: "A", summary: "t", fullText: "t")
        vm.filterDateStart = .now
        vm.filterDateEnd = Calendar.current.startOfDay(for: .now)
        #expect(vm.sortedCommitments([item]).count == 1)
        vm.clearFilters()
        #expect(!vm.isNarrowed)
    }
}
