import Foundation
import SwiftData

enum SharedModelContainer {
    /// One container per process, so that the app and the intents running in
    /// it see each other's changes at once.
    static let shared = Result { LaunchArguments.isUITesting ? try inMemory() : try create() }

    static func create() throws -> ModelContainer {
        let schema = Schema(versionedSchema: SeddlySchemaV1.self)
        let config = ModelConfiguration(
            schema: schema,
            groupContainer: .identifier(AppConstants.appGroupIdentifier)
        )
        do {
            return try ModelContainer(
                for: schema,
                migrationPlan: SeddlyMigrationPlan.self,
                configurations: [config]
            )
        } catch {
            AppLogger.general.error("Could not open the store: \(error.localizedDescription, privacy: .public)")
            throw StoreError.cannotOpen(underlying: error)
        }
    }

    /// In-memory store with the full schema, for previews and tests.
    static func inMemory() throws -> ModelContainer {
        let schema = Schema(versionedSchema: SeddlySchemaV1.self)
        return try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
    }

    enum StoreError: LocalizedError {
        case cannotOpen(underlying: any Error)

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let underlying):
                String(localized: "Seddly couldn't open its data: \(underlying.localizedDescription)")
            }
        }

        // Reinstalling would delete the ledger, so it is never the advice.
        var recoverySuggestion: String? {
            String(
                localized: "Your data has not been deleted. Free up some storage, restart your device and open Seddly again. If this keeps happening, contact support@seddly.com before reinstalling."
            )
        }
    }
}
