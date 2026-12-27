import Foundation
import SwiftData
import Testing
@testable import Seddly

/// Stands in for a store written by an older build: its model doesn't match
/// the current schema.
@Model
final class LegacyStoreRecord {
    var title: String = ""
    init(title: String) { self.title = title }
}

@Suite("Store schema")
struct MigrationPlanTests {
    /// Nothing has shipped, so there is one version. A second one needs its own
    /// copies of the models and a stage, or existing stores will not open.
    @Test("One version, and a stage for every later one")
    func versions() {
        #expect(SeddlyMigrationPlan.schemas.count == 1)
        #expect(SeddlyMigrationPlan.stages.count == SeddlyMigrationPlan.schemas.count - 1)
    }

    @Test("A store opens with every model")
    func opens() throws {
        let container = try SharedModelContainer.inMemory()
        #expect(Set(container.schema.entities.map(\.name)) == [
            "LocalCommitment", "LocalEntity", "ProcessingQueue", "PrivacyAuditEntry", "CustomWorkflow", "SyncTombstone",
        ])
    }
}

/// Real files, because an in-memory store never has an older version.
@Suite("Store on disk", .serialized)
struct StoreOnDiskTests {
    private let folder: URL
    private var url: URL { folder.appendingPathComponent("Seddly.store") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("StoreOnDisk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func entityNames(in container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<LocalEntity>()).map(\.name)
    }

    @Test("The app's open keeps what an earlier launch saved")
    func reopensWithPlan() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let container = try SharedModelContainer.create(url: url)
            let context = ModelContext(container)
            context.insert(LocalEntity(name: "Landlord"))
            try context.save()
        }
        #expect(SharedModelContainer.state(ofStoreAt: url) == .current)
        let reopened = try SharedModelContainer.create(url: url)
        #expect(try entityNames(in: reopened) == ["Landlord"])
    }

    @Test("Other processes open a current store")
    func extensionOpensCurrentStore() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let container = try SharedModelContainer.create(url: url)
            let context = ModelContext(container)
            context.insert(LocalEntity(name: "Cable Co"))
            try context.save()
        }
        let container = try SharedModelContainer.openExisting(url: url)
        #expect(try entityNames(in: container) == ["Cable Co"])
    }

    @Test("Other processes don't create a missing store")
    func extensionLeavesMissingStore() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(SharedModelContainer.state(ofStoreAt: url) == .missing)
        #expect(throws: SharedModelContainer.StoreError.self) { try SharedModelContainer.openExisting(url: url) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Other processes leave an older store for the app to migrate")
    func extensionLeavesOlderStore() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let schema = Schema([LegacyStoreRecord.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
            let context = ModelContext(container)
            context.insert(LegacyStoreRecord(title: "old"))
            try context.save()
        }
        #expect(SharedModelContainer.state(ofStoreAt: url) == .otherVersion)
        do {
            _ = try SharedModelContainer.openExisting(url: url)
            Issue.record("An older store was opened")
        } catch let error as SharedModelContainer.StoreError {
            guard case .needsApp = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(error.errorDescription?.contains("Open Seddly") == true)
        }
        // Untouched: still the old model, with its row.
        #expect(SharedModelContainer.state(ofStoreAt: url) == .otherVersion)
        let schema = Schema([LegacyStoreRecord.self])
        let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
        #expect(try ModelContext(old).fetch(FetchDescriptor<LegacyStoreRecord>()).map(\.title) == ["old"])
    }

    @Test("A failed open is tried again, a success is kept")
    func cacheKeepsOnlySuccess() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        struct Locked: Error {}
        let cache = ContainerCache()
        var attempts = 0
        #expect(throws: Locked.self) {
            try cache.value {
                attempts += 1
                throw Locked()
            }
        }
        let first = try cache.value {
            attempts += 1
            return try SharedModelContainer.inMemory()
        }
        let second = try cache.value {
            attempts += 1
            return try SharedModelContainer.inMemory()
        }
        #expect(attempts == 2)
        #expect(first === second)
    }

    @Test("Without its store the app runs on a temporary one and says why")
    @MainActor
    func temporaryStore() throws {
        struct Locked: Error {}
        let (container, problem) = AppServices.openStore(.failure(Locked()))
        #expect(problem != nil)
        let isTemporary = container.configurations.allSatisfy { $0.isStoredInMemoryOnly }
        #expect(isTemporary)
        let (_, none) = AppServices.openStore(.success(try SharedModelContainer.inMemory()))
        #expect(none == nil)
    }
}
