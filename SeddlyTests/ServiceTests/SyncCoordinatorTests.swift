import Foundation
import SwiftData
import Testing
@testable import Seddly

/// A server in memory that follows docs/BACKEND_CONTRACT.md: it stamps
/// `updated_at`, returns the stored rows and never revives a deleted one.
private actor FakeServer: SyncRemote {
    private(set) var commitments: [UUID: CommitmentRecord] = [:]
    private(set) var entities: [UUID: EntityRecord] = [:]
    private(set) var batchSizes: [Int] = []
    private var refused: Set<UUID> = []
    private var taken: Set<UUID> = []
    private var purged: [PurgedID] = []
    private(set) var purgeCursors: [SyncRules.Cursor?] = []
    private var gone: Set<UUID> = []
    private var isDown = false
    private var isLapsed = false
    private var clock = Date.now
    private var beforePull: @Sendable () async -> Void = {}

    func seed(_ record: CommitmentRecord, at date: Date) {
        var record = record
        record.updatedAt = date
        commitments[record.id] = record
    }

    func refuse(_ id: UUID) { refused.insert(id) }
    func take(_ id: UUID) { taken.insert(id) }
    func purge(_ id: UUID, isListed: Bool = true) {
        commitments[id] = nil
        gone.insert(id)
        if isListed { purged.append(PurgedID(kind: "commitments", id: id)) }
    }
    nonisolated func acting(as userID: String) -> FakeServer { self }
    func hold(_ action: @escaping @Sendable () async -> Void) { beforePull = action }
    func setLapsed(_ value: Bool) { isLapsed = value }
    func setDown(_ value: Bool) { isDown = value }
    func commitment(_ id: UUID) -> CommitmentRecord? { commitments[id] }

    func push<Row: Codable & Sendable>(_ rows: [Row], table: String) async throws -> [Row] {
        if isDown { throw BackendError(.serviceUnavailable) }
        if isLapsed { throw BackendError(.subscriptionRequired) }
        clock = max(clock, .now).addingTimeInterval(0.001)
        if let records = rows as? [CommitmentRecord] {
            if records.contains(where: { refused.contains($0.id) }) { throw BackendError(.invalidRequest) }
            if let id = records.first(where: { taken.contains($0.id) })?.id {
                throw BackendError(.invalidRequest, status: 409, takenID: id)
            }
            batchSizes.append(records.count)
            let stored = records.filter { !gone.contains($0.id) }.map { record in
                if let existing = commitments[record.id], existing.deletedAt != nil { return existing }
                var record = record
                record.updatedAt = clock
                commitments[record.id] = record
                return record
            }
            return stored as? [Row] ?? []
        }
        let records = rows as? [EntityRecord] ?? []
        let stored = records.map { record in
            var record = record
            record.updatedAt = clock
            entities[record.id] = record
            return record
        }
        return stored as? [Row] ?? []
    }

    func delete(_ ids: [UUID], table: String, at date: Date) async throws {
        if isDown { throw BackendError(.serviceUnavailable) }
        clock = max(clock, .now).addingTimeInterval(0.001)
        for id in ids {
            if table == "commitments" {
                commitments[id]?.deletedAt = clock
                commitments[id]?.updatedAt = clock
            } else {
                entities[id]?.deletedAt = clock
                entities[id]?.updatedAt = clock
            }
        }
    }

    func pull<Row: Decodable & Sendable>(
        _ type: Row.Type, table: String, cursor: SyncRules.Cursor?, offset: Int
    ) async throws -> [Row] {
        await beforePull()
        try Task.checkCancellation()
        if isDown { throw BackendError(.serviceUnavailable) }
        guard offset == 0 else { return [] }
        if table == "commitments" { return Array(commitments.values) as? [Row] ?? [] }
        return Array(entities.values) as? [Row] ?? []
    }

    func purgedIDs(after cursor: SyncRules.Cursor?, offset: Int) async throws -> [PurgedID] {
        if isDown { throw BackendError(.serviceUnavailable) }
        purgeCursors.append(cursor)
        return offset == 0 ? purged : []
    }
}

@MainActor
@Suite("Sync")
struct SyncCoordinatorTests {
    private let server = FakeServer()
    private let store = CommitmentStore { nil }
    private let context: ModelContext
    private let sync: SyncCoordinator

    init() throws {
        context = try TestStore.context()
        let defaults = try #require(UserDefaults(suiteName: "sync-tests-\(UUID().uuidString)"))
        sync = SyncCoordinator(remote: server, store: store, defaults: defaults)
    }

    private func record(_ summary: String, id: UUID = UUID(), entity: String = "Acme") -> CommitmentRecord {
        CommitmentRecord(LocalCommitment(entityName: entity, summary: summary, fullText: summary, id: id))
    }

    private func local() throws -> [LocalCommitment] { try context.fetch(FetchDescriptor<LocalCommitment>()) }

    @discardableResult
    private func add(_ summary: String) throws -> LocalCommitment {
        try store.add(
            CommitmentDraft(entityName: "Acme", summary: summary, fullText: summary, source: .manual), in: context
        )
    }

    private func expectSynced() {
        guard case .synced = sync.state else {
            Issue.record("Sync ended as \(sync.state)")
            return
        }
    }

    @Test("Insert: rows travel in both directions")
    func insert() async throws {
        let mine = try add("Pay the invoice")
        await server.seed(record("Fix the roof", entity: "Landlord"), at: .now)

        await sync.sync(userID: "user", in: context)

        expectSynced()
        #expect(await server.commitment(mine.id)?.summary == "Pay the invoice")
        #expect(mine.isDirty == false)
        let pulled = try #require(try local().first { $0.summary == "Fix the roof" })
        #expect(pulled.isDirty == false)
        #expect(pulled.person?.name == "Landlord")
        #expect(sync.pendingCount == 0)
    }

    @Test("An item in the review queue is uploaded once it is kept")
    func reviewQueue() async throws {
        let found = try store.add(CommitmentDraft(
            entityName: "Acme", summary: "Maybe", fullText: "Maybe", source: .shareSheet, needsReview: true
        ), in: context)
        await sync.sync(userID: "user", in: context)
        #expect(await server.commitment(found.id) == nil)

        try store.keepReviewed(found)
        await sync.sync(userID: "user", in: context)
        #expect(await server.commitment(found.id) != nil)
    }

    @Test("Update: an edit reaches the server, and one from there reaches this device")
    func update() async throws {
        let mine = try add("Pay the invoice")
        await sync.sync(userID: "user", in: context)

        store.finish([mine], as: .fulfilled)
        await sync.sync(userID: "user", in: context)
        #expect(await server.commitment(mine.id)?.status == .fulfilled)

        var remote = try #require(await server.commitment(mine.id))
        remote.summary = "Pay the invoice in full"
        await server.seed(remote, at: .now.addingTimeInterval(60))
        await sync.sync(userID: "user", in: context)
        #expect(mine.summary == "Pay the invoice in full")
        #expect(try local().count == 1)
    }

    @Test("Delete: a deletion is uploaded and does not come back")
    func deleteHere() async throws {
        let mine = try add("Pay the invoice")
        let id = mine.id
        await sync.sync(userID: "user", in: context)

        try store.delete([mine], in: context)
        #expect(try context.fetchCount(FetchDescriptor<SyncTombstone>()) == 1)
        await sync.sync(userID: "user", in: context)

        #expect(await server.commitment(id)?.deletedAt != nil)
        #expect(try local().isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<SyncTombstone>()) == 0)
    }

    @Test("Delete: a deletion made elsewhere removes the row here")
    func deleteElsewhere() async throws {
        let mine = try add("Pay the invoice")
        await sync.sync(userID: "user", in: context)

        var remote = try #require(await server.commitment(mine.id))
        remote.deletedAt = .now
        await server.seed(remote, at: .now.addingTimeInterval(60))
        await sync.sync(userID: "user", in: context)

        #expect(try local().isEmpty)
    }

    @Test("Conflict: the newer edit wins", arguments: [true, false])
    func conflict(remoteIsNewer: Bool) async throws {
        let mine = try add("Original")
        await sync.sync(userID: "user", in: context)

        store.update(mine) { $0.summary = "Edited here" }
        var remote = try #require(await server.commitment(mine.id))
        remote.summary = "Edited there"
        await server.seed(remote, at: mine.updatedAt.addingTimeInterval(remoteIsNewer ? 60 : -60))
        await sync.sync(userID: "user", in: context)

        let winner = remoteIsNewer ? "Edited there" : "Edited here"
        #expect(mine.summary == winner)
        #expect(await server.commitment(mine.id)?.summary == winner)
    }

    @Test("An outage keeps the changes and says why")
    func outage() async throws {
        let mine = try add("Pay the invoice")
        await server.setDown(true)
        await sync.sync(userID: "user", in: context)
        #expect(sync.state == .failed(.serviceUnavailable))
        #expect(mine.isDirty)
        #expect(sync.pendingCount > 0)

        await server.setDown(false)
        await sync.sync(userID: "user", in: context)
        expectSynced()
        #expect(mine.isDirty == false)
    }

    @Test("One refused row does not hold back the others")
    func refusedRow() async throws {
        let good = try add("Good")
        let bad = try add("Bad")
        await server.refuse(bad.id)
        await sync.sync(userID: "user", in: context)

        #expect(await server.commitment(good.id) != nil)
        #expect(bad.syncFailureRaw != nil)
        #expect(sync.rejectedCount == 1)
    }

    @Test("Large ledgers are uploaded in batches")
    func batches() async throws {
        let count = SyncRules.pushBatchSize + 5
        let drafts = (0 ..< count).map {
            CommitmentDraft(entityName: "Acme", summary: "Item \($0)", fullText: "Item \($0)", source: .manual)
        }
        try store.add(drafts, in: context)
        await sync.sync(userID: "user", in: context)
        #expect(await server.batchSizes == [SyncRules.pushBatchSize, 5])
    }

    @Test("Another account: synced rows stay with the old one, unsent work continues under new ids", arguments: [true, false])
    func changedUser(signsOutFirst: Bool) async throws {
        try add("Untouched")
        let edited = try add("Edited")
        await sync.sync(userID: "first", in: context)
        let oldID = edited.id
        store.update(edited) { $0.summary = "Edited later" }
        let unsent = try add("Never sent")
        let unsentID = unsent.id
        if signsOutFirst { sync.stop() }

        await server.setDown(true)
        await sync.sync(userID: "second", in: context)

        #expect(Set(try local().map(\.summary)) == ["Edited later", "Never sent"])
        #expect(edited.id != oldID)
        #expect(unsent.id != unsentID)
        #expect(edited.isDirty && edited.lastSyncedAt == nil)
    }

    @Test("A row purged on the server goes here too, listed or missing from the answer", arguments: [true, false])
    func purged(isListed: Bool) async throws {
        let mine = try add("Pay the invoice")
        await sync.sync(userID: "user", in: context)
        await sync.sync(userID: "user", in: context)
        await server.purge(mine.id, isListed: isListed)
        store.update(mine) { $0.summary = "Edited" }
        try add("Another")

        await sync.sync(userID: "user", in: context)
        expectSynced()
        #expect(try local().map(\.summary) == ["Another"])
        // Each look starts where the pull before it ended.
        let cursors = await server.purgeCursors
        #expect(cursors.count == 3 && cursors[0] == nil && cursors[2] != nil)
    }

    @Test("An id that belongs to another account is replaced and the batch sent again")
    func takenID() async throws {
        let mine = try add("Pay the invoice")
        let other = try add("Fix the roof")
        let oldID = mine.id
        await server.take(oldID)
        await sync.sync(userID: "user", in: context)

        expectSynced()
        #expect(mine.id != oldID)
        #expect(await server.commitment(mine.id)?.summary == "Pay the invoice")
        #expect(await server.commitment(other.id) != nil)
        #expect(!mine.isDirty && sync.rejectedCount == 0)
    }

    @Test("Pausing waits for the running sync, which then adds nothing")
    func pause() async throws {
        await server.seed(record("From another device"), at: .now)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        await server.hold {
            start.yield()
            try? await Task.sleep(for: .seconds(60))
        }
        let running = Task { await sync.sync(userID: "user", in: context) }
        for await _ in started { break }

        await sync.pause()
        await running.value
        #expect(try local().isEmpty)
        #expect(sync.state == .idle)

        // Nothing starts until the deletion is over.
        await server.hold {}
        await sync.sync(userID: "user", in: context)
        #expect(try local().isEmpty)
        sync.resume()
        await sync.sync(userID: "user", in: context)
        #expect(try local().count == 1)
    }

    @Test("The same user continues after signing out and in again")
    func returningUser() async throws {
        let mine = try add("Pay the invoice")
        let id = mine.id
        await sync.sync(userID: "user", in: context)
        sync.stop()
        await sync.sync(userID: "user", in: context)
        #expect(try local().map(\.id) == [id])
        expectSynced()
    }

    @Test("Deletions reach the server after the subscription lapsed")
    func lapsed() async throws {
        let mine = try add("Pay the invoice")
        let id = mine.id
        await sync.sync(userID: "user", in: context)
        await server.setLapsed(true)
        try store.delete([mine], in: context)

        await sync.sendDeletions(userID: "someone else", in: context)
        #expect(await server.commitment(id)?.deletedAt == nil)
        await sync.sendDeletions(userID: "user", in: context)
        #expect(await server.commitment(id)?.deletedAt != nil)
        #expect(try context.fetchCount(FetchDescriptor<SyncTombstone>()) == 0)
    }
}
