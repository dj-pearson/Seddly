import CoreData
import Foundation
import SwiftData

enum SharedModelContainer {
    /// The store for the Share Extension, the widget and intents. It never
    /// migrates: a store that is missing or at another schema version throws
    /// `StoreError.needsApp`, and only the app may bring it up to date.
    ///
    /// One container per process, so that the app and the intents running in
    /// it see each other's changes at once. Only a store that opened is kept; a
    /// failure is tried again on the next call.
    static var shared: Result<ModelContainer, any Error> {
        Result { try cache.value { LaunchArguments.isUITesting ? try inMemory() : try openExisting() } }
    }

    /// The app's store. The app is the only process that migrates.
    static func openForApp() -> Result<ModelContainer, any Error> {
        Result { try cache.value { LaunchArguments.isUITesting ? try inMemory() : try create() } }
    }

    private static let cache = ContainerCache()

    static var schema: Schema { Schema(versionedSchema: SeddlySchemaV1.self) }

    /// The App Group store, or a store at `url` for tests.
    ///
    /// SwiftData stops the process when the App Group isn't in the
    /// entitlements (an unsigned test build), so that is checked first and
    /// thrown as an error the caller can recover from.
    static func configuration(url: URL? = nil) throws -> ModelConfiguration {
        if let url { return ModelConfiguration(schema: schema, url: url) }
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier) != nil else {
            AppLogger.general.fault("The App Group \(AppConstants.appGroupIdentifier, privacy: .public) isn't in this build's entitlements")
            throw StoreError.noAppGroup
        }
        return ModelConfiguration(schema: schema, groupContainer: .identifier(AppConstants.appGroupIdentifier))
    }

    /// Opens the store and migrates it if needed. App only.
    static func create(url: URL? = nil) throws -> ModelContainer {
        do {
            return try ModelContainer(
                for: schema,
                migrationPlan: SeddlyMigrationPlan.self,
                configurations: [try configuration(url: url)]
            )
        } catch {
            AppLogger.general.error("Could not open the store: \(error.localizedDescription, privacy: .public)")
            throw StoreError.cannotOpen(underlying: error)
        }
    }

    /// Opens the store only if it exists and already has the current schema,
    /// so nothing is migrated. For every process other than the app.
    static func openExisting(url: URL? = nil) throws -> ModelContainer {
        let configuration = try configuration(url: url)
        let state = state(ofStoreAt: configuration.url)
        guard state == .current else {
            AppLogger.general.notice("Store left for the app to open: \(String(describing: state), privacy: .public)")
            throw StoreError.needsApp
        }
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            AppLogger.general.error("Could not open the store: \(error.localizedDescription, privacy: .public)")
            throw StoreError.cannotOpen(underlying: error)
        }
    }

    enum StoreState: Equatable, Sendable {
        case missing
        case current
        /// Older or newer than this build's schema, or unreadable.
        case otherVersion
    }

    /// Compares the store's metadata with the current model, without opening it.
    static func state(ofStoreAt url: URL) -> StoreState {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url),
              let model = NSManagedObjectModel.makeManagedObjectModel(for: SeddlySchemaV1.models) else {
            return .otherVersion
        }
        return model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) ? .current : .otherVersion
    }

    /// In-memory store with the full schema, for previews and tests.
    static func inMemory() throws -> ModelContainer {
        try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    enum StoreError: LocalizedError {
        case cannotOpen(underlying: any Error)
        /// Missing or at another schema version: only the app may create or
        /// migrate it.
        case needsApp
        /// The build isn't signed with the App Group, so there is no shared
        /// store to open.
        case noAppGroup

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let underlying):
                String(localized: "Seddly couldn't open its data: \(underlying.localizedDescription)")
            case .needsApp:
                String(localized: "Open Seddly to finish setting up your data, then try again.")
            case .noAppGroup:
                String(localized: "This copy of Seddly isn't set up to keep data.")
            }
        }

        // Reinstalling would delete the ledger, so it is never the advice.
        var recoverySuggestion: String? {
            switch self {
            case .cannotOpen:
                String(
                    localized: """
                    Your data has not been deleted. Free up some storage, restart your device and open Seddly \
                    again. If this keeps happening, contact support@seddly.com before reinstalling.
                    """
                )
            case .needsApp, .noAppGroup:
                nil
            }
        }
    }
}

/// Keeps the first container that opened. Failures are not kept, so the next
/// call tries again.
final class ContainerCache: @unchecked Sendable {
    private let lock = NSLock()
    private var container: ModelContainer?

    /// Held while opening, so two threads never open two containers.
    func value(_ open: () throws -> ModelContainer) throws -> ModelContainer {
        lock.lock()
        defer { lock.unlock() }
        if let container { return container }
        let opened = try open()
        container = opened
        return opened
    }
}
