import Foundation

/// Decisions from the Sync section of docs/BACKEND_CONTRACT.md, kept free of
/// storage and networking so every branch can be tested.
enum SyncRules {
    static let pageSize = 500
    static let pushBatchSize = 100
    /// Re-reads the last minute so rows committed out of order are not missed.
    /// Merging is idempotent, so repeats are harmless.
    static let cursorOverlap: TimeInterval = 60

    struct LocalState: Equatable, Sendable {
        var isDirty: Bool
        var updatedAt: Date
        /// Server stamp of the version this device last sent or received.
        var lastSyncedAt: Date?
    }

    enum Decision: Equatable, Sendable {
        case insert
        case takeRemote
        case keepLocal
        case deleteLocal
        case ignore
    }

    static func merge(
        local: LocalState?,
        hasLocalTombstone: Bool,
        remoteUpdatedAt: Date,
        remoteDeletedAt: Date?
    ) -> Decision {
        // Deletion is final in both directions: a deleted row never comes back.
        if remoteDeletedAt != nil { return local == nil ? .ignore : .deleteLocal }
        if hasLocalTombstone { return .ignore }
        guard let local else { return .insert }
        // A version this device already has is no news, even if the server's
        // clock puts it after an edit made here since.
        if let seen = local.lastSyncedAt, remoteUpdatedAt <= seen { return .keepLocal }
        guard local.isDirty else { return .takeRemote }
        return local.updatedAt > remoteUpdatedAt ? .keepLocal : .takeRemote
    }

    enum AccountChange: Equatable, Sendable {
        case remove
        case renewID
        case keep
    }

    /// What happens to a row when another account signs in. An id belongs to
    /// one account for ever, so a row that may have reached the previous one
    /// can only continue under a new id. An unedited copy stays over there.
    static func accountChange(hasPreviousAccount: Bool, wasSynced: Bool, isDirty: Bool) -> AccountChange {
        if wasSynced, !isDirty { return .remove }
        return hasPreviousAccount || wasSynced ? .renewID : .keep
    }

    /// The row may have been edited while the request was in flight.
    static func clearsDirtyFlag(sentUpdatedAt: Date, currentUpdatedAt: Date) -> Bool {
        currentUpdatedAt <= sentUpdatedAt
    }

    /// Position in the server's `(updated_at, id)` order.
    struct Cursor: Codable, Equatable, Sendable {
        var updatedAt: Date
    }

    /// Cursor after a page has been merged and saved. Never moves backwards.
    static func advance(_ cursor: Cursor?, mergedPage: [Date]) -> Cursor? {
        guard let newest = mergedPage.max() else { return cursor }
        guard let cursor, cursor.updatedAt >= newest else { return Cursor(updatedAt: newest) }
        return cursor
    }

    static func pullQuery(table: String, cursor: Cursor?, offset: Int) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "updated_at.asc,id.asc"),
            URLQueryItem(name: "limit", value: String(pageSize)),
        ]
        if let cursor {
            let from = cursor.updatedAt.addingTimeInterval(-cursorOverlap)
            items.append(URLQueryItem(name: "updated_at", value: "gt." + WireDate.string(from)))
        }
        if offset > 0 { items.append(URLQueryItem(name: "offset", value: String(offset))) }
        return items
    }

    /// Where the next look for purged ids starts, once this one is done. A
    /// deletion before the last pull arrived as an ordinary row, so only later
    /// ones can have been purged unseen.
    static func purgeCursor(_ cursors: Cursor?...) -> Cursor? {
        cursors.compactMap(\.self).min { $0.updatedAt < $1.updatedAt }
    }

    static func purgedQuery(cursor: Cursor?, offset: Int) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "kind", value: "in.(commitments,entities)")]
        if let cursor {
            let from = cursor.updatedAt.addingTimeInterval(-cursorOverlap)
            items.append(URLQueryItem(name: "deleted_at", value: "gt." + WireDate.string(from)))
        }
        items += [
            URLQueryItem(name: "select", value: "kind,id,deleted_at"),
            URLQueryItem(name: "order", value: "deleted_at,id"),
            URLQueryItem(name: "limit", value: String(pageSize)),
        ]
        if offset > 0 { items.append(URLQueryItem(name: "offset", value: String(offset))) }
        return items
    }

    static func hasNextPage(received: Int) -> Bool { received == pageSize }

    /// Pages overlap a little. Another device may update a row while we page,
    /// which moves it to the end and shifts the rest up; without the overlap
    /// the shifted rows would be skipped.
    static let pageOverlap = 50

    static func nextOffset(after offset: Int) -> Int { offset + pageSize - pageOverlap }

    /// Two devices can each create "Comcast" before they meet. Both keep the
    /// one with the lower id, so they agree without asking each other.
    static func survivor(_ a: UUID, _ b: UUID) -> UUID {
        a.uuidString < b.uuidString ? a : b
    }
}

/// The server side of sync. `BackendClient` in the app, a fake in tests.
protocol SyncRemote: Sendable {
    /// The remote for one user's rows. It refuses once another one signed in.
    func acting(as userID: String) -> Self
    func push<Row: Codable & Sendable>(_ rows: [Row], table: String) async throws -> [Row]
    /// Marks rows deleted. Allowed without a subscription, unlike `push`.
    func delete(_ ids: [UUID], table: String, at date: Date) async throws
    func pull<Row: Decodable & Sendable>(
        _ type: Row.Type, table: String, cursor: SyncRules.Cursor?, offset: Int
    ) async throws -> [Row]
    func purgedIDs(after cursor: SyncRules.Cursor?, offset: Int) async throws -> [PurgedID]
}

/// What happened to an uploaded batch.
struct UploadResult<Row: SyncRecord>: Sendable {
    /// The rows as the server has them now.
    var stored: [Row]
    /// Old to new ids, for rows whose id was another account's.
    var renewed: [UUID: UUID] = [:]
    /// Rows the server deleted for good. They must go here too.
    var purged: [UUID] = []
}

extension SyncRemote {
    /// Pushes `rows`. If an id is taken, that row gets a new one and the batch
    /// is sent again.
    func upload<Row: SyncRecord>(_ rows: [Row], table: String) async throws -> UploadResult<Row> {
        var rows = rows
        var renewed: [UUID: UUID] = [:]
        while true {
            do {
                let stored = try await push(rows, table: table)
                let answered = Set(stored.map(\.id))
                return UploadResult(
                    stored: stored, renewed: renewed, purged: rows.map(\.id).filter { !answered.contains($0) }
                )
            } catch let error as BackendError {
                // Each row is renewed once at most, so this ends.
                guard let taken = error.takenID, let index = rows.firstIndex(where: { $0.id == taken }),
                      renewed[taken] == nil, !renewed.values.contains(taken) else { throw error }
                rows[index].id = UUID()
                renewed[taken] = rows[index].id
            }
        }
    }
}

extension BackendClient: SyncRemote {}
