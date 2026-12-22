import Foundation
import SwiftData

/// Forgets screenshots that were deleted from Photos.
@MainActor
enum PhotoCleanupService {
    /// Clears the link on commitments and drops finished queue rows. Items
    /// still waiting for the user or for the AI are kept: their text is stored
    /// and may be the only copy of a promise.
    static func run(in context: ModelContext) async {
        // With limited access a missing photo only means "not shared with us".
        guard PhotoLibraryService.access() == .full else { return }
        do {
            let referenced = try await referencedPhotos(in: context.container)
            guard !referenced.isEmpty else { return }

            let missing = referenced.subtracting(await PhotoLibraryService.existing(among: Array(referenced)))
            guard !missing.isEmpty else { return }
            try forget(missing, in: context)
        } catch {
            AppLogger.processing.error("Photo cleanup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Every screenshot ever scanned has a row, so this can be thousands. It
    /// runs off the main thread, with a context of its own.
    private nonisolated static func referencedPhotos(in container: ModelContainer) async throws -> Set<String> {
        let context = ModelContext(container)
        var linked = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.screenshotAssetID != nil })
        linked.propertiesToFetch = [\.screenshotAssetID]
        var queued = FetchDescriptor<ProcessingQueue>()
        queued.propertiesToFetch = [\.screenshotAssetID]
        let ids = try context.fetch(linked).compactMap(\.screenshotAssetID) + context.fetch(queued).map(\.screenshotAssetID)
        return Set(ids.filter { !$0.hasPrefix(AppConstants.sharedItemPrefix) })
    }

    static func forget(_ missing: Set<String>, in context: ModelContext) throws {
        let linked = try context.fetch(
            FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.screenshotAssetID != nil })
        )
        for commitment in linked {
            if let id = commitment.screenshotAssetID, missing.contains(id) { commitment.screenshotAssetID = nil }
        }

        for row in try context.fetch(FetchDescriptor<ProcessingQueue>()) where missing.contains(row.screenshotAssetID) {
            switch row.processingStatus {
            case .completed, .skipped: context.delete(row)
            case .pending where row.extractedText == nil: context.delete(row)
            case .pending, .awaitingReview: break
            }
        }
        try context.save()
    }
}
