import Foundation

/// Remembers which Live Activities the user swiped away. iOS doesn't keep them,
/// so one that the app started and didn't end, but that is gone, was dismissed.
struct LiveActivityRecord: Codable, Equatable, Sendable {
    /// A new deadline is news, so it may be shown again.
    struct Entry: Codable, Equatable, Sendable {
        var commitmentID: UUID
        var deadline: Date
    }

    private(set) var started: Entry?
    private(set) var dismissed: [Entry] = []

    /// Call before changing any activity.
    ///
    /// - Parameters:
    ///   - present: commitments whose activity still exists.
    ///   - isAllowed: false when Live Activities are off in Settings. iOS then
    ///     removes them, which says nothing about this one.
    mutating func noteState(present: Set<UUID>, isAllowed: Bool, now: Date = .now) {
        if let started, !present.contains(started.commitmentID) {
            if isAllowed { dismissed.append(started) }
            self.started = nil
        }
        dismissed.removeAll { now.timeIntervalSince($0.deadline) > 7 * 24 * 3_600 }
    }

    func allows(_ entry: Entry) -> Bool { !dismissed.contains(entry) }

    /// The one that is shown now, or nil when the app ended it.
    mutating func noteShown(_ entry: Entry?) { started = entry }
}
