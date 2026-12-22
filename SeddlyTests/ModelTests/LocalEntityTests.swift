import Foundation
import Testing
@testable import Seddly

@Suite("LocalEntity score")
struct LocalEntityTests {
    private func entity(_ statuses: [CommitmentStatus]) -> LocalEntity {
        let entity = LocalEntity(name: "Acme Corp")
        entity.commitments = statuses.map {
            LocalCommitment(entityName: "Acme Corp", summary: "Task", fullText: "t", status: $0)
        }
        return entity
    }

    @Test("There is no score until a commitment was kept or missed")
    func noOutcomeYet() {
        for statuses in [[], [.pending], [.pending, .disputed, .dismissed]] as [[CommitmentStatus]] {
            let entity = entity(statuses)
            #expect(entity.score.rate == nil)
            #expect(entity.scoreExplanation == nil)
            #expect(entity.shareableScoreCard.contains("None was fulfilled or missed yet"))
        }
    }

    @Test("The score counts only kept and missed commitments")
    func rate() {
        #expect(entity([.fulfilled, .fulfilled]).score.rate == 1)
        #expect(entity([.fulfilled, .overdue, .pending, .disputed, .dismissed]).score.rate == 0.5)
        #expect(entity([.overdue]).score.rate == 0)
    }

    @Test("The shared overview says whose records it uses and gives no grade")
    func scoreCard() {
        let card = entity([.fulfilled, .overdue, .pending]).shareableScoreCard
        #expect(card.contains("Acme Corp: my records in Seddly"))
        #expect(card.contains("1 of 2 finished or missed commitments were fulfilled"))
        #expect(card.contains("1 overdue"))
        #expect(!card.localizedCaseInsensitiveContains("grade"))
    }
}
