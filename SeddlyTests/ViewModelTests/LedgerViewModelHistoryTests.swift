import Foundation
import Testing
@testable import Seddly

@MainActor
@Suite("LedgerViewModel History Limit Tests")
struct LedgerViewModelHistoryTests {
    private func makeCommitment(daysAgo: Int, status: CommitmentStatus = .fulfilled) -> LocalCommitment {
        let commitment = LocalCommitment(
            entityName: "Entity",
            summary: "\(daysAgo) days ago",
            fullText: "test",
            status: status
        )
        commitment.createdAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        return commitment
    }

    @Test("The free plan hides finished items older than 30 days, but nothing that is still open")
    func freeTierLimit() {
        let recent = makeCommitment(daysAgo: 5)
        let old = makeCommitment(daysAgo: 45)

        let open = makeCommitment(daysAgo: 300, status: .pending)

        let result = LedgerViewModel.shownHistory([recent, old, open], tier: .free)
        #expect(result.map(\.summary) == ["5 days ago", "300 days ago"])
    }

    @Test("Pro hides finished items older than a year")
    func proTierLimit() {
        let recent = makeCommitment(daysAgo: 60)
        let old = makeCommitment(daysAgo: 400)

        let result = LedgerViewModel.shownHistory([recent, old], tier: .pro)
        #expect(result.count == 1)
        #expect(result[0].summary == "60 days ago")
    }

    @Test("Pro+ shows everything")
    func proPlusTierNoLimit() {
        let recent = makeCommitment(daysAgo: 5)
        let old = makeCommitment(daysAgo: 500)

        let result = LedgerViewModel.shownHistory([recent, old], tier: .proPlus)
        #expect(result.count == 2)
    }

    @Test("finishSelected updates selected commitments")
    func finishSelected() {
        let vm = LedgerViewModel()
        let c1 = LocalCommitment(entityName: "A", summary: "One", fullText: "t")
        let c2 = LocalCommitment(entityName: "B", summary: "Two", fullText: "t")
        let c3 = LocalCommitment(entityName: "C", summary: "Three", fullText: "t")

        vm.isSelecting = true
        vm.selectedCommitments = [c1.id, c3.id]

        vm.finishSelected(in: [c1, c2, c3], as: .fulfilled)
        #expect(c1.status == .fulfilled)
        #expect(c2.status == .pending)
        #expect(c3.status == .fulfilled)
        #expect(vm.selectedCommitments.isEmpty)
    }

    @Test("bulkUpdateCategory updates selected commitments")
    func bulkUpdateCategory() {
        let vm = LedgerViewModel()
        let c1 = LocalCommitment(entityName: "A", summary: "One", fullText: "t")
        let c2 = LocalCommitment(entityName: "B", summary: "Two", fullText: "t")

        vm.isSelecting = true
        vm.selectedCommitments = [c1.id, c2.id]

        vm.bulkUpdateCategory(.housing, in: [c1, c2])
        #expect(c1.category == .housing)
        #expect(c2.category == .housing)
    }

    @Test("Undo restores what each selected item was before")
    func undo() throws {
        let context = try TestStore.context()
        let vm = LedgerViewModel()
        let pending = LocalCommitment(entityName: "A", summary: "One", fullText: "t")
        let disputed = LocalCommitment(entityName: "B", summary: "Two", fullText: "t", status: .disputed)
        for item in [pending, disputed] { context.insert(item) }

        vm.selectedCommitments = [pending.id, disputed.id]
        vm.performUndoably("Marked as fulfilled", on: vm.selected(in: [pending, disputed])) {
            vm.finishSelected(in: [pending, disputed], as: .fulfilled)
        }
        #expect(pending.status == .fulfilled)
        #expect(vm.undo?.message == "Marked as fulfilled")

        vm.performUndo()
        #expect(pending.status == .pending)
        #expect(disputed.status == .disputed)
        #expect(vm.undo == nil)
    }

    @Test("The ledger header counts accepted open commitments, not items waiting for review")
    func summaryCounts() {
        func make(_ status: CommitmentStatus, daysLate: Int? = nil, review: Bool = false) -> LocalCommitment {
            LocalCommitment(
                entityName: "Entity", summary: "Item", fullText: "test",
                deadline: daysLate.map { Calendar.current.date(byAdding: .day, value: -$0, to: .now) ?? .now },
                status: status, needsAIProcessing: review
            )
        }
        let snoozed = make(.pending)
        snoozed.snoozedUntil = Calendar.current.date(byAdding: .day, value: 3, to: .now)
        let commitments = [
            make(.pending), make(.pending), make(.disputed), make(.overdue, daysLate: 3),
            make(.pending, review: true), make(.pending, review: true), make(.overdue, daysLate: 2, review: true),
            make(.fulfilled), make(.dismissed), snoozed,
        ]

        let counts = LedgerViewModel.summaryCounts(commitments)
        #expect(counts.overdue == 1)
        // Disputed, finished and snoozed items aren't counted either.
        #expect(counts.pending == 2)
        let onlyReview = LedgerViewModel.summaryCounts([make(.pending, review: true)])
        #expect(onlyReview.overdue == 0 && onlyReview.pending == 0)
    }
}
