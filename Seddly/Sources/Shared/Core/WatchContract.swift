import Foundation

/// What the phone tells the watch. Sent as application context, so only the
/// newest snapshot matters and it is delivered even if the watch was asleep.
struct WatchSnapshot: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Hashable, Identifiable, Sendable {
        var id: UUID
        var entityName: String
        var summary: String
        var deadline: Date?
        var dollarAmount: Decimal?
        var status: CommitmentStatus

        var urgency: UrgencyLevel { DeadlineRules.urgency(status: status, deadline: deadline) }
    }

    var generatedAt: Date
    /// Most urgent first, at most `itemLimit`.
    var items: [Item]
    var openCount: Int
    var overdueCount: Int

    /// Keeps the payload well below the application-context size limit.
    static let itemLimit = 40
    static let textLimit = 160

    static let empty = WatchSnapshot(generatedAt: .distantPast, items: [], openCount: 0, overdueCount: 0)

    init(generatedAt: Date, items: [Item], openCount: Int, overdueCount: Int) {
        self.generatedAt = generatedAt
        self.items = items
        self.openCount = openCount
        self.overdueCount = overdueCount
    }

    /// Builds a snapshot from every commitment; closed ones are dropped here.
    init(all: [Item], now: Date = .now, calendar: Calendar = .current) {
        let open = all.filter(\.status.isOpen)
        let sorted = open.sorted { a, b in
            let left = a.deadline ?? .distantFuture
            let right = b.deadline ?? .distantFuture
            return left != right ? left < right : a.id.uuidString < b.id.uuidString
        }
        self.init(
            generatedAt: now,
            items: sorted.prefix(Self.itemLimit).map { item in
                var item = item
                item.entityName = String(item.entityName.prefix(Self.textLimit))
                item.summary = String(item.summary.prefix(Self.textLimit))
                return item
            },
            openCount: open.count,
            overdueCount: open.filter {
                DeadlineRules.isOverdue(status: $0.status, deadline: $0.deadline, now: now, calendar: calendar)
            }.count
        )
    }

    /// Applied on the watch right after the user taps Fulfilled, until the
    /// phone confirms with a new snapshot.
    func removing(_ id: UUID, now: Date = .now) -> WatchSnapshot {
        guard let removed = items.first(where: { $0.id == id }) else { return self }
        var copy = self
        copy.items.removeAll { $0.id == id }
        copy.openCount = max(0, openCount - 1)
        if DeadlineRules.isOverdue(status: removed.status, deadline: removed.deadline, now: now) {
            copy.overdueCount = max(0, overdueCount - 1)
        }
        return copy
    }
}

extension WatchSnapshot {
    /// Overdue count at a later moment, because the watch keeps showing this
    /// snapshot after midnight. Only `items` are known in detail.
    func overdueCount(at date: Date, calendar: Calendar = .current) -> Int {
        max(overdueCount, items.filter {
            DeadlineRules.isOverdue(status: $0.status, deadline: $0.deadline, now: date, calendar: calendar)
        }.count)
    }
}

/// The last snapshot, kept in the watch's App Group for the watch app and its
/// complication. App Groups are not shared between watch and phone.
struct WatchSnapshotStore: Sendable {
    private static let key = "watchSnapshot"
    var suiteName = AppConstants.appGroupIdentifier

    private var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }

    func load() -> WatchSnapshot? {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
    }

    func save(_ snapshot: WatchSnapshot) {
        // Encoding plain values can't fail; an unreadable entry would only be
        // replaced by the phone's next snapshot.
        defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.key)
    }
}

/// What the watch asks the phone to do. Queued by the system until delivered.
struct WatchCommand: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable {
        case fulfill
        case requestSnapshot
    }

    var action: Action
    var commitmentID: UUID?
    var issuedAt: Date
}

/// Dictionaries accepted by WatchConnectivity, each holding one JSON payload.
enum WatchMessage {
    static let snapshotKey = "snapshot"
    static let commandKey = "command"

    static func dictionary(_ snapshot: WatchSnapshot) throws -> [String: Any] {
        [snapshotKey: try JSONEncoder().encode(snapshot)]
    }

    static func dictionary(_ command: WatchCommand) throws -> [String: Any] {
        [commandKey: try JSONEncoder().encode(command)]
    }

    static func snapshot(in message: [String: Any]) -> WatchSnapshot? {
        (message[snapshotKey] as? Data).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
    }

    static func command(in message: [String: Any]) -> WatchCommand? {
        (message[commandKey] as? Data).flatMap { try? JSONDecoder().decode(WatchCommand.self, from: $0) }
    }
}
