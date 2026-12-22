import Foundation
import SwiftData

/// A row deleted on this device that the server does not know about yet.
///
/// Removed once the server confirms. While it exists a pull must not bring the
/// row back.
@Model
final class SyncTombstone {
    @Attribute(.unique) var recordID: UUID
    var tableRaw: String
    var deletedAt: Date

    enum Table: String, Sendable {
        case commitments
        case entities
    }

    var table: Table? { Table(rawValue: tableRaw) }

    init(recordID: UUID, table: Table, deletedAt: Date) {
        self.recordID = recordID
        self.tableRaw = table.rawValue
        self.deletedAt = deletedAt
    }
}
