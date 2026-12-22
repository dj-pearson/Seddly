import Foundation

/// Tracks how far the screenshot library has been read.
///
/// The cursor is the creation date of the newest screenshot up to which every
/// earlier one has been recorded. It never jumps to "now", so an interrupted
/// or capped scan resumes where it stopped.
enum ScanCursor {
    static let batchSize = 100

    struct Item: Equatable, Sendable {
        var id: String
        var createdAt: Date
    }

    /// The order to handle items in: oldest first, so the cursor can follow.
    static func batches(_ items: [Item]) -> [[Item]] {
        let sorted = items.sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id }
        return stride(from: 0, to: sorted.count, by: batchSize).map {
            Array(sorted[$0 ..< min($0 + batchSize, sorted.count)])
        }
    }

    /// - Parameters:
    ///   - items: everything found since the current cursor.
    ///   - recorded: ids that now have a queue row (whatever their state).
    static func advance(from current: Date?, items: [Item], recorded: Set<String>) -> Date? {
        var cursor = current
        for item in items.sorted(by: { $0.createdAt < $1.createdAt }) {
            guard recorded.contains(item.id) else { break }
            if let existing = cursor { cursor = max(existing, item.createdAt) } else { cursor = item.createdAt }
        }
        return cursor
    }
}
