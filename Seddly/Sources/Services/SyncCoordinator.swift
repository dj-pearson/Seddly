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
        /// Moves only after a complete look, so that an interrupted run can't
        /// skip one.
        var purged: SyncRules.Cursor?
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
    @ObservationIgnored private var isPaused = false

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
        guard !isPaused else { return }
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

    /// Sends deletions only. A lapsed subscription ends uploads, but what the
    /// user deletes must still disappear from the server.
    func sendDeletions(userID: String, in context: ModelContext) async {
        while let running { await running.value }
        guard !isPaused, metadata?.userID == userID else { return }
        let task = Task {
            defer { self.running = nil }
            do {
                try await self.pushTombstones(context, to: self.remote.acting(as: userID))
            } catch {
                // They stay in the store, and the next pass sends them.
                let failure = BackendError(wrapping: error).failure
                AppLogger.sync.error("Deletions not sent: \(failure.rawValue, privacy: .public)")
            }
            self.updatePendingCount(in: context)
        }
        running = task
        await task.value
    }

    /// Stops syncing and returns once nothing is running any more, so that an
    /// answer on its way can't bring back what is about to be deleted.
    func pause() async {
        isPaused = true
        scheduled?.cancel()
        while let running {
            running.cancel()
            await running.value
        }
    }

    func resume() { isPaused = false }

    /// Stops the sync that is running, as `pause` does, without pausing the
    /// next one. Unsent rows stay pending.
    func cancelRunning() {
        scheduled?.cancel()
        running?.cancel()
    }

    /// Ends syncing after a sign-out. Whose rows these are is remembered: if
    /// the same user returns, sync continues, and `prepare` handles another.
    func stop() {
        scheduled?.cancel()
        running?.cancel()
        state = .idle
        pendingCount = 0
        rejectedCount = 0
    }

    /// After all data was deleted, here and on the server.
    func reset() {
        stop()
        metadata = nil
    }

    func updatePendingCount(in context: ModelContext) {
        let commitments = try? context.fetchCount(FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { $0.isDirty && !$0.needsAIProcessing }
        ))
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
        let remote = remote.acting(as: userID)
        do {
            var current = try prepare(userID: userID, context: context, isManual: isManual)
            try await pullEntities(&current, from: remote, context: context)
            try await pullCommitments(&current, from: remote, context: context)
            // Never before the rows: what is purged in between would be missed.
            try await pullPurgedIDs(&current, from: remote, context: context)
            linkEntities(in: context)
            // First, because the server accepts these even when it refuses the
            // uploads for lack of a subscription.
            try await pushTombstones(context, to: remote)
            try await pushEntities(context, to: remote)
            let uploaded = try await pushCommitments(context, to: remote)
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
            state = failure == .cancelled ? metadata?.lastSync.map { .synced($0) } ?? .idle : .failed(failure)
            // Pages merged before the error are already saved.
            store.publish(context, change: .derived)
            AppLogger.sync.error("Sync stopped: \(failure.rawValue, privacy: .public)")
        }
    }

    /// Starts over when a different user signed in.
    private func prepare(userID: String, context: ModelContext, isManual: Bool) throws -> Metadata {
        if isManual {
            let refused = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.syncFailureRaw != nil })
            for commitment in try context.fetch(refused) { commitment.syncFailureRaw = nil }
        }
        if let metadata, metadata.userID == userID { return metadata }

        let hasPrevious = metadata != nil
        for row in try context.fetch(FetchDescriptor<LocalCommitment>()) {
            switch SyncRules.accountChange(
                hasPreviousAccount: hasPrevious, wasSynced: row.lastSyncedAt != nil, isDirty: row.isDirty
            ) {
            case .remove:
                context.delete(row)
                continue
            case .renewID: row.id = UUID()
            case .keep: break
            }
            row.isDirty = true
            row.lastSyncedAt = nil
            row.syncFailureRaw = nil
        }
        for row in try context.fetch(FetchDescriptor<LocalEntity>()) {
            switch SyncRules.accountChange(
                hasPreviousAccount: hasPrevious, wasSynced: row.lastSyncedAt != nil, isDirty: row.isDirty
            ) {
            case .remove:
                // `linkEntities` adds a person again if a kept row needs them.
                context.delete(row)
                continue
            case .renewID: row.id = UUID()
            case .keep: break
            }
            row.isDirty = true
            row.lastSyncedAt = nil
        }
        // These belong to the previous account, which this user can't reach.
        for tombstone in try context.fetch(FetchDescriptor<SyncTombstone>()) { context.delete(tombstone) }
        try context.save()
        let fresh = Metadata(userID: userID)
        metadata = fresh
        return fresh
    }

    // MARK: - Pull

    private func pullCommitments(
        _ current: inout Metadata, from remote: any SyncRemote, context: ModelContext
    ) async throws {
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

    private func pullEntities(
        _ current: inout Metadata, from remote: any SyncRemote, context: ModelContext
    ) async throws {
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

    private func pullPurgedIDs(
        _ current: inout Metadata, from remote: any SyncRemote, context: ModelContext
    ) async throws {
        var offset = 0
        while true {
            let page = try await remote.purgedIDs(after: current.purged, offset: offset)
            let ids = { (table: SyncTombstone.Table) in page.filter { $0.kind == table.rawValue }.map(\.id) }
            try removeCommitments(ids(.commitments), context: context)
            try removeEntities(ids(.entities), context: context)
            try context.save()
            guard SyncRules.hasNextPage(received: page.count) else { break }
            offset = SyncRules.nextOffset(after: offset)
        }
        current.purged = SyncRules.purgeCursor(current.commitments, current.entities)
        metadata = current
    }

    private func removeCommitments(_ ids: [UUID], context: ModelContext) throws {
        guard !ids.isEmpty else { return }
        let rows = FetchDescriptor<LocalCommitment>(predicate: #Predicate { ids.contains($0.id) })
        for row in try context.fetch(rows) { context.delete(row) }
    }

    private func removeEntities(_ ids: [UUID], context: ModelContext) throws {
        guard !ids.isEmpty else { return }
        let rows = FetchDescriptor<LocalEntity>(predicate: #Predicate { ids.contains($0.id) })
        for row in try context.fetch(rows) { context.delete(row) }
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
                local: existing.map { .init(isDirty: $0.isDirty, updatedAt: $0.updatedAt, lastSyncedAt: $0.lastSyncedAt) },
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
                if existing.entityName != record.entityName { existing.person = nil }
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
                local: existing.map { .init(isDirty: $0.isDirty, updatedAt: $0.updatedAt, lastSyncedAt: $0.lastSyncedAt) },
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
        for commitment in folded.commitments { commitment.person = kept }
        // Rows the server never saw simply disappear.
        if folded.lastSyncedAt != nil { store.addTombstone(for: folded, in: context) }
        byID[folded.id] = nil
        context.delete(folded)
    }

    private func tombstoneIDs(_ ids: [UUID], context: ModelContext) throws -> Set<UUID> {
        let descriptor = FetchDescriptor<SyncTombstone>(predicate: #Predicate { ids.contains($0.recordID) })
        return Set(try context.fetch(descriptor).map(\.recordID))
    }

    /// The server stores names only; the relationship is rebuilt here.
    private func linkEntities(in context: ModelContext) {
        let loose = (try? context.fetch(FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.person == nil }))) ?? []
        for commitment in loose where commitment.entityName != OnDeviceParser.unknownCounterparty {
            commitment.person = store.entity(named: commitment.entityName, in: context)
        }
    }

    // MARK: - Push

    private func pushEntities(_ context: ModelContext, to remote: any SyncRemote) async throws {
        let dirty = try context.fetch(FetchDescriptor<LocalEntity>(predicate: #Predicate { $0.isDirty }))
        // Edits made after this moment are not in the records.
        let sentAt = Date.now
        for batch in dirty.map({ EntityRecord($0) }).chunked(into: SyncRules.pushBatchSize) {
            let result = try await remote.upload(batch, table: "entities")
            for (old, new) in result.renewed {
                let taken = FetchDescriptor<LocalEntity>(predicate: #Predicate { $0.id == old })
                try context.fetch(taken).first?.id = new
            }
            try removeEntities(result.purged, context: context)
            let returned = result.stored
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

    private func pushTombstones(_ context: ModelContext, to remote: any SyncRemote) async throws {
        let all = try context.fetch(FetchDescriptor<SyncTombstone>())
        for batch in all.chunked(into: SyncRules.pushBatchSize) {
            let ids = batch.map(\.recordID)
            for table in [SyncTombstone.Table.commitments, .entities] {
                let deleted = batch.filter { $0.table == table }.map(\.recordID)
                if !deleted.isEmpty { try await remote.delete(deleted, table: table.rawValue, at: .now) }
            }

            let confirmed = FetchDescriptor<SyncTombstone>(predicate: #Predicate { ids.contains($0.recordID) })
            for tombstone in try context.fetch(confirmed) { context.delete(tombstone) }
            try context.save()
        }
    }

    /// Returns how many rows were stored.
    private func pushCommitments(_ context: ModelContext, to remote: any SyncRemote) async throws -> Int {
        // On another device an item from the review queue would look confirmed.
        let dirty = try context.fetch(FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { $0.isDirty && $0.syncFailureRaw == nil && !$0.needsAIProcessing }
        ))
        // Edits made after this moment are not in the records.
        let sentAt = Date.now
        var stored = 0
        for batch in dirty.map({ CommitmentRecord($0) }).chunked(into: SyncRules.pushBatchSize) {
            do {
                let result = try await remote.upload(batch, table: "commitments")
                try confirm(result, sentAt: sentAt, context: context)
                stored += result.stored.count
            } catch let error as BackendError where error.failure == .invalidRequest {
                // One bad row fails the whole batch. Find it, so that the
                // others are not held back.
                stored += try await pushOneByOne(batch, to: remote, sentAt: sentAt, context: context)
            }
        }
        return stored
    }

    private func pushOneByOne(
        _ batch: [CommitmentRecord], to remote: any SyncRemote, sentAt: Date, context: ModelContext
    ) async throws -> Int {
        var stored = 0
        for record in batch {
            do {
                let result = try await remote.upload([record], table: "commitments")
                try confirm(result, sentAt: sentAt, context: context)
                stored += result.stored.count
            } catch let error as BackendError where error.failure == .invalidRequest {
                let id = record.id
                let descriptor = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == id })
                try context.fetch(descriptor).first?.syncFailureRaw = error.failure.rawValue
                try context.save()
            }
        }
        return stored
    }

    private func confirm(_ result: UploadResult<CommitmentRecord>, sentAt: Date, context: ModelContext) throws {
        for (old, new) in result.renewed {
            let taken = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == old })
            try context.fetch(taken).first?.id = new
        }
        try removeCommitments(result.purged, context: context)
        let returned = result.stored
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
