import Foundation
import Observation
import SwiftData

/// Keeps the ledger equal on every device of a signed-in Pro+ user.
///
/// Pull first, then push, following docs/BACKEND_CONTRACT.md. The decisions are
/// in `SyncRules`; this class applies them to the store.
@MainActor
@Observable
final class SyncCoordinator {
    enum State: Equatable {
        case idle
        case syncing
        case synced(Date)
        case failed(ServiceFailure)
    }

    private struct Metadata: Codable {
        var userID: String
        var commitments: SyncRules.Cursor?
        var entities: SyncRules.Cursor?
        var lastSync: Date?
    }

    private(set) var state: State = .idle
    /// Changes on this device the server doesn't have yet.
    private(set) var pendingCount = 0
    /// Rows the server refused. They stay here and are tried again after an
    /// edit or a manual sync.
    private(set) var rejectedCount = 0

    @ObservationIgnored private let remote: any SyncRemote
    @ObservationIgnored private let store: CommitmentStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var scheduled: Task<Void, Never>?

    private static let metadataKey = "syncMetadata"

    init(remote: any SyncRemote, store: CommitmentStore, defaults: UserDefaults = .standard) {
        self.remote = remote
        self.store = store
        self.defaults = defaults
        if let last = metadata?.lastSync { state = .synced(last) }
    }

    private var metadata: Metadata? {
        get { defaults.data(forKey: Self.metadataKey).flatMap { try? JSONDecoder().decode(Metadata.self, from: $0) } }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                defaults.removeObject(forKey: Self.metadataKey)
                return
            }
            defaults.set(data, forKey: Self.metadataKey)
        }
    }

    // MARK: - Entry points

    /// Runs one sync. Callers that arrive while it runs wait for it, then run
    /// again, because their change may have come too late for the first.
    ///
    /// - Parameter isManual: also retries rows the server refused before.
    func sync(userID: String, in context: ModelContext, isManual: Bool = false) async {
        while let running { await running.value }
        let task = Task { await self.run(userID: userID, context: context, isManual: isManual) }
        running = task
        await task.value
    }

    /// Syncs shortly after an edit, once per burst of edits.
    func schedule(userID: String, in context: ModelContext) {
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self.sync(userID: userID, in: context)
        }
    }

    /// Forgets the server. The ledger stays; a later sign-in uploads all of it.
    func stop() {
        scheduled?.cancel()
        metadata = nil
        state = .idle
        pendingCount = 0
        rejectedCount = 0
    }

    func updatePendingCount(in context: ModelContext) {
        let commitments = try? context.fetchCount(FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.isDirty }))
        let entities = try? context.fetchCount(FetchDescriptor<LocalEntity>(predicate: #Predicate { $0.isDirty }))
        let deleted = try? context.fetchCount(FetchDescriptor<SyncTombstone>())
        pendingCount = (commitments ?? 0) + (entities ?? 0) + (deleted ?? 0)
        rejectedCount = (try? context.fetchCount(
            FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.syncFailureRaw != nil })
        )) ?? 0
    }

    // MARK: - One run

    private func run(userID: String, context: ModelContext, isManual: Bool) async {
        defer { running = nil }
        state = .syncing
        do {
            var current = try prepare(userID: userID, context: context, isManual: isManual)
            try await pullEntities(&current, context: context)
            try await pullCommitments(&current, context: context)
            linkEntities(in: context)
            try await pushEntities(context)
            try await pushTombstones(context)
            let uploaded = try await pushCommitments(context)
            if uploaded > 0 { PrivacyAuditService.recordCloudSync(commitmentCount: uploaded, in: context) }
            try store.save(context, change: .derived)

            updatePendingCount(in: context)
            let now = Date.now
            current.lastSync = now
            metadata = current
            state = .synced(now)
        } catch {
            updatePendingCount(in: context)
            let failure = BackendError(wrapping: error).failure
            state = .failed(failure)
            // Pages merged before the error are already saved.
            store.publish(context, change: .derived)
            AppLogger.sync.error("Sync stopped: \(failure.rawValue, privacy: .public)")
        }
    }

    /// Starts over when a different user signed in: nothing on this device is
    /// known to be on their server.
    private func prepare(userID: String, context: ModelContext, isManual: Bool) throws -> Metadata {
        if isManual {
            let refused = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.syncFailureRaw != nil })
            for commitment in try context.fetch(refused) { commitment.syncFailureRaw = nil }
        }
        if let metadata, metadata.userID == userID { return metadata }

        for commitment in try context.fetch(FetchDescriptor<LocalCommitment>()) {
            commitment.isDirty = true
            commitment.lastSyncedAt = nil
            commitment.syncFailureRaw = nil
        }
        for entity in try context.fetch(FetchDescriptor<LocalEntity>()) {
            entity.isDirty = true
            entity.lastSyncedAt = nil
        }
        for tombstone in try context.fetch(FetchDescriptor<SyncTombstone>()) { context.delete(tombstone) }
        try context.save()
        let fresh = Metadata(userID: userID)
        metadata = fresh
        return fresh
    }

    // MARK: - Pull

    private func pullCommitments(_ current: inout Metadata, context: ModelContext) async throws {
        let start = current.commitments
        var offset = 0
        while true {
            let page = try await remote.pull(CommitmentRecord.self, table: "commitments", cursor: start, offset: offset)
            try mergeCommitments(page, context: context)
            // The cursor moves only once the page is in the store.
            try context.save()
            current.commitments = SyncRules.advance(current.commitments, mergedPage: page.compactMap(\.updatedAt))
            metadata = current
            guard SyncRules.hasNextPage(received: page.count) else { return }
            offset = SyncRules.nextOffset(after: offset)
        }
    }

    private func pullEntities(_ current: inout Metadata, context: ModelContext) async throws {
        let start = current.entities
        var offset = 0
        while true {
            let page = try await remote.pull(EntityRecord.self, table: "entities", cursor: start, offset: offset)
            try mergeEntities(page, context: context)
            try context.save()
            current.entities = SyncRules.advance(current.entities, mergedPage: page.compactMap(\.updatedAt))
            metadata = current
            guard SyncRules.hasNextPage(received: page.count) else { return }
            offset = SyncRules.nextOffset(after: offset)
        }
    }

    private func mergeCommitments(_ page: [CommitmentRecord], context: ModelContext) throws {
        guard !page.isEmpty else { return }
        let ids = page.map(\.id)
        let local = try context.fetch(FetchDescriptor<LocalCommitment>(predicate: #Predicate { ids.contains($0.id) }))
        var byID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tombstones = try tombstoneIDs(ids, context: context)

        for record in page {
            guard let updatedAt = record.updatedAt else { throw BackendError(.badResponse) }
            let existing = byID[record.id]
            let decision = SyncRules.merge(
                local: existing.map { .init(isDirty: $0.isDirty, updatedAt: $0.updatedAt) },
                hasLocalTombstone: tombstones.contains(record.id),
                remoteUpdatedAt: updatedAt,
                remoteDeletedAt: record.deletedAt
            )
            switch decision {
            case .insert:
                let commitment = LocalCommitment(
                    entityName: record.entityName, summary: record.summary, fullText: record.fullText, id: record.id
                )
                record.apply(to: commitment, serverUpdatedAt: updatedAt)
                context.insert(commitment)
                byID[record.id] = commitment
            case .takeRemote:
                guard let existing else { continue }
                if existing.entityName != record.entityName { existing.entity = nil }
                record.apply(to: existing, serverUpdatedAt: updatedAt)
            case .deleteLocal:
                if let existing { context.delete(existing) }
                byID[record.id] = nil
            case .keepLocal, .ignore:
                break
            }
        }
    }

    private func mergeEntities(_ page: [EntityRecord], context: ModelContext) throws {
        guard !page.isEmpty else { return }
        let all = try context.fetch(FetchDescriptor<LocalEntity>())
        var byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tombstones = try tombstoneIDs(page.map(\.id), context: context)

        for record in page {
            guard let updatedAt = record.updatedAt else { throw BackendError(.badResponse) }
            let existing = byID[record.id]
            let decision = SyncRules.merge(
                local: existing.map { .init(isDirty: $0.isDirty, updatedAt: $0.updatedAt) },
                hasLocalTombstone: tombstones.contains(record.id),
                remoteUpdatedAt: updatedAt,
                remoteDeletedAt: record.deletedAt
            )
            switch decision {
            case .insert, .takeRemote:
                let entity = existing ?? LocalEntity(name: record.name, id: record.id)
                if existing == nil {
                    context.insert(entity)
                    byID[record.id] = entity
                }
                entity.name = record.name
                entity.createdAt = record.createdAt
                entity.updatedAt = updatedAt
                entity.lastSyncedAt = updatedAt
                entity.isDirty = false
                try foldDuplicate(of: entity, among: &byID, context: context)
            case .deleteLocal:
                if let existing { context.delete(existing) }
                byID[record.id] = nil
            case .keepLocal, .ignore:
                break
            }
        }
    }

    /// Two devices created the same person before they met.
    private func foldDuplicate(
        of entity: LocalEntity, among byID: inout [UUID: LocalEntity], context: ModelContext
    ) throws {
        let key = EntityMatcher.key(entity.name)
        guard let twin = byID.values.first(where: { $0.id != entity.id && EntityMatcher.key($0.name) == key }) else {
            return
        }
        let keepsEntity = SyncRules.survivor(entity.id, twin.id) == entity.id
        let (kept, folded) = keepsEntity ? (entity, twin) : (twin, entity)
        for commitment in folded.commitments { commitment.entity = kept }
        // Rows the server never saw simply disappear.
        if folded.lastSyncedAt != nil { try store.addTombstone(for: folded, in: context) }
        byID[folded.id] = nil
        context.delete(folded)
    }

    private func tombstoneIDs(_ ids: [UUID], context: ModelContext) throws -> Set<UUID> {
        let descriptor = FetchDescriptor<SyncTombstone>(predicate: #Predicate { ids.contains($0.recordID) })
        return Set(try context.fetch(descriptor).map(\.recordID))
    }

    /// The server stores names only; the relationship is rebuilt here.
    private func linkEntities(in context: ModelContext) {
        let loose = (try? context.fetch(FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.entity == nil }))) ?? []
        for commitment in loose where commitment.entityName != OnDeviceParser.unknownCounterparty {
            commitment.entity = store.entity(named: commitment.entityName, in: context)
        }
    }

    // MARK: - Push

    private func pushEntities(_ context: ModelContext) async throws {
        let dirty = try context.fetch(FetchDescriptor<LocalEntity>(predicate: #Predicate { $0.isDirty }))
        // Edits made after this moment are not in the records.
        let sentAt = Date.now
        for batch in dirty.map({ EntityRecord($0) }).chunked(into: SyncRules.pushBatchSize) {
            let returned = try await remote.push(batch, table: "entities")
            let ids = returned.map(\.id)
            let rows = try context.fetch(FetchDescriptor<LocalEntity>(predicate: #Predicate { ids.contains($0.id) }))
            let stamps = Dictionary(returned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for row in rows {
                guard let answer = stamps[row.id] else { continue }
                if answer.deletedAt != nil {
                    context.delete(row)
                    continue
                }
                row.lastSyncedAt = answer.updatedAt
                if SyncRules.clearsDirtyFlag(sentUpdatedAt: sentAt, currentUpdatedAt: row.updatedAt) { row.isDirty = false }
            }
            try context.save()
        }
    }

    private func pushTombstones(_ context: ModelContext) async throws {
        let all = try context.fetch(FetchDescriptor<SyncTombstone>())
        for batch in all.chunked(into: SyncRules.pushBatchSize) {
            let ids = batch.map(\.recordID)
            let decoder = JSONDecoder()
            let commitments = try batch.filter { $0.table == .commitments }
                .map { try decoder.decode(CommitmentRecord.self, from: $0.payload) }
            let entities = try batch.filter { $0.table == .entities }
                .map { try decoder.decode(EntityRecord.self, from: $0.payload) }
            if !commitments.isEmpty { _ = try await remote.push(commitments, table: "commitments") }
            if !entities.isEmpty { _ = try await remote.push(entities, table: "entities") }

            let confirmed = FetchDescriptor<SyncTombstone>(predicate: #Predicate { ids.contains($0.recordID) })
            for tombstone in try context.fetch(confirmed) { context.delete(tombstone) }
            try context.save()
        }
    }

    /// Returns how many rows were stored.
    private func pushCommitments(_ context: ModelContext) async throws -> Int {
        let dirty = try context.fetch(FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { $0.isDirty && $0.syncFailureRaw == nil }
        ))
        // Edits made after this moment are not in the records.
        let sentAt = Date.now
        var stored = 0
        for batch in dirty.map({ CommitmentRecord($0) }).chunked(into: SyncRules.pushBatchSize) {
            do {
                let returned = try await remote.push(batch, table: "commitments")
                try confirm(returned, sentAt: sentAt, context: context)
                stored += returned.count
            } catch let error as BackendError where error.failure == .invalidRequest {
                // One bad row fails the whole batch. Find it, so that the
                // others are not held back.
                stored += try await pushOneByOne(batch, sentAt: sentAt, context: context)
            }
        }
        return stored
    }

    private func pushOneByOne(
        _ batch: [CommitmentRecord], sentAt: Date, context: ModelContext
    ) async throws -> Int {
        var stored = 0
        for record in batch {
            do {
                let returned = try await remote.push([record], table: "commitments")
                try confirm(returned, sentAt: sentAt, context: context)
                stored += returned.count
            } catch let error as BackendError where error.failure == .invalidRequest {
                let id = record.id
                let descriptor = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == id })
                try context.fetch(descriptor).first?.syncFailureRaw = error.failure.rawValue
                try context.save()
            }
        }
        return stored
    }

    private func confirm(_ returned: [CommitmentRecord], sentAt: Date, context: ModelContext) throws {
        let ids = returned.map(\.id)
        let rows = try context.fetch(FetchDescriptor<LocalCommitment>(predicate: #Predicate { ids.contains($0.id) }))
        let answers = Dictionary(returned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for row in rows {
            guard let answer = answers[row.id] else { continue }
            if answer.deletedAt != nil {
                // Deleted on another device; the server never revives a row.
                context.delete(row)
                continue
            }
            row.lastSyncedAt = answer.updatedAt
            if SyncRules.clearsDirtyFlag(sentUpdatedAt: sentAt, currentUpdatedAt: row.updatedAt) { row.isDirty = false }
        }
        try context.save()
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
