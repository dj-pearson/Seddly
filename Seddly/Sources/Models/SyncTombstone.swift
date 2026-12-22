import Foundation
import SwiftData

/// A row deleted on this device that the server does not know about yet.
///
/// Holds the full record because the upload is an upsert, and removed once the
/// server confirms. While it exists a pull must not bring the row back.
@Model
final class SyncTombstone {
    @Attribute(.unique) var recordID: UUID
    var tableRaw: String
    var payload: Data
    var deletedAt: Date

    enum Table: String, Sendable {
        case commitments
        case entities
    }

    var table: Table? { Table(rawValue: tableRaw) }

    init(recordID: UUID, table: Table, payload: Data, deletedAt: Date) {
        self.recordID = recordID
        self.tableRaw = table.rawValue
        self.payload = payload
        self.deletedAt = deletedAt
    }
}
