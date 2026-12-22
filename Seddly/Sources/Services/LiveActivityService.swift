import ActivityKit
import Foundation

/// Shows the commitment that is due next on the Lock Screen and in the Dynamic
/// Island, one at a time, from the day before its deadline until a day after.
enum LiveActivityService {
    struct Candidate: Equatable, Sendable {
        var id: UUID
        var entityName: String
        var summary: String
        var deadline: Date
        /// The moment it becomes overdue: the end of the deadline's day.
        var dueBy: Date

        var entry: LiveActivityRecord.Entry { .init(commitmentID: id, deadline: deadline) }
    }

    private static let window: TimeInterval = 24 * 3_600

    /// Runs one at a time, so two updates can't both start an activity.
    @MainActor private static var last: Task<Void, Never>?

    @MainActor
    static func reconcile(_ candidates: [Candidate]) {
        let previous = last
        last = Task {
            await previous?.value
            await show(candidates)
        }
    }

    static func next(from candidates: [Candidate], now: Date = .now) -> Candidate? {
        candidates
            .filter { abs($0.dueBy.timeIntervalSince(now)) < window }
            .min { $0.dueBy < $1.dueBy }
    }

    private static func show(_ candidates: [Candidate]) async {
        let isAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
        var record = AppGroupDefaults.liveActivity
        let present = Activity<CommitmentActivityAttributes>.activities.filter { $0.activityState != .dismissed }
        record.noteState(
            present: Set(present.compactMap { UUID(uuidString: $0.attributes.commitmentID) }), isAllowed: isAllowed
        )
        defer { AppGroupDefaults.liveActivity = record }

        let target = isAllowed ? next(from: candidates.filter { record.allows($0.entry) }) : nil
        record.noteShown(nil)
        var isShown = false
        for activity in present {
            // iOS ends one after some hours. It can't be updated then, but a new
            // one may take its place.
            guard !isShown, activity.activityState != .ended, let target,
                  activity.attributes.commitmentID == target.id.uuidString,
                  activity.attributes.entityName == target.entityName else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            await activity.update(content(target))
            record.noteShown(target.entry)
            isShown = true
        }
        guard !isShown, let target else { return }
        do {
            _ = try Activity.request(
                attributes: CommitmentActivityAttributes(
                    commitmentID: target.id.uuidString, entityName: target.entityName
                ),
                content: content(target),
                pushType: nil
            )
            record.noteShown(target.entry)
        } catch {
            // Not allowed to start from the background; the next launch will.
            AppLogger.general.info("Live Activity not started: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func content(
        _ target: Candidate
    ) -> ActivityContent<CommitmentActivityAttributes.ContentState> {
        ActivityContent(
            state: .init(summary: target.summary, deadline: target.dueBy),
            staleDate: target.dueBy.addingTimeInterval(3_600)
        )
    }
}
