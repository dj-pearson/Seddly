import Foundation

/// Suggests people and companies that were saved under several names. The user
/// decides; `CommitmentStore.mergeEntities` does the merge.
enum EntityMergingService {
    struct MergeSuggestion: Identifiable {
        let primary: LocalEntity
        let duplicates: [LocalEntity]
        let confidence: Double

        var id: UUID { primary.id }
    }

    static func findMergeCandidates(entities: [LocalEntity]) -> [MergeSuggestion] {
        // The name used most stays.
        let sorted = entities.sorted { $0.totalCommitments > $1.totalCommitments }
        return EntityMatcher.groups(names: sorted.map(\.name)).map { group in
            MergeSuggestion(
                primary: sorted[group.primary],
                duplicates: group.duplicates.map { sorted[$0] },
                confidence: group.confidence
            )
        }
    }
}
