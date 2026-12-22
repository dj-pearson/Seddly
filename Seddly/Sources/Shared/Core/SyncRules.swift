import Foundation

/// Decisions from the Sync section of docs/BACKEND_CONTRACT.md, kept free of
/// storage and networking so every branch can be tested.
enum SyncRules {
    static let pageSize = 500
    static let pushBatchSize = 100
    /// Re-reads the last few seconds so rows committed out of order are not
    /// missed. Merging is idempotent, so repeats are harmless.
    static let cursorOverlap: TimeInterval = 5

    struct LocalState: Equatable, Sendable {
        var isDirty: Bool
        var updatedAt: Date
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
        guard local.isDirty else { return .takeRemote }
        return local.updatedAt > remoteUpdatedAt ? .keepLocal : .takeRemote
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
    func push<Row: Codable & Sendable>(_ rows: [Row], table: String) async throws -> [Row]
    func pull<Row: Decodable & Sendable>(
        _ type: Row.Type, table: String, cursor: SyncRules.Cursor?, offset: Int
    ) async throws -> [Row]
}

extension BackendClient: SyncRemote {}
