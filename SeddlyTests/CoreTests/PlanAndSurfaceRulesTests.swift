import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

@Suite("Plan limit")
struct PlanLimitTests {
    @Test("The fifth fits, the sixth doesn't", arguments: [(4, 1, true), (5, 1, false), (3, 2, true), (4, 2, false), (9, 0, true)])
    func room(active: Int, adding: Int, fits: Bool) {
        #expect(PlanLimit.hasRoom(active: active, adding: adding, limit: 5) == fits)
        #expect(PlanLimit.hasRoom(active: active, adding: adding, limit: nil))
    }

    @Test("Finished items and those in the review queue don't use a slot")
    func active() {
        for status in CommitmentStatus.allCases {
            #expect(PlanLimit.isActive(status: status, needsReview: false) == !status.isFinished)
            #expect(!PlanLimit.isActive(status: status, needsReview: true))
        }
    }
}

@Suite("Calendar rules")
struct CalendarRulesTests {
    private func action(
        hasEvent: Bool = true, returns: Bool = false, finished: Bool = false, deadline: Bool = true, changed: Bool = true
    ) -> CalendarRules.Action {
        CalendarRules.action(
            hasEvent: hasEvent, returnsOnReopen: returns, isFinished: finished, hasDeadline: deadline, isChanged: changed
        )
    }

    @Test("An event follows its commitment")
    func withEvent() {
        #expect(action() == .update)
        #expect(action(changed: false) == .none)
        #expect(action(finished: true) == .remove)
        #expect(action(finished: true, changed: false) == .remove)
        #expect(action(deadline: false) == .remove)
    }

    @Test("Only an event that finishing removed comes back")
    func withoutEvent() {
        #expect(action(hasEvent: false) == .none)
        #expect(action(hasEvent: false, returns: true) == .create)
        #expect(action(hasEvent: false, returns: true, finished: true) == .none)
        #expect(action(hasEvent: false, returns: true, deadline: false) == .none)
    }
}

@Suite("Dismissed Live Activities")
struct LiveActivityRecordTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func entry(_ id: UUID = UUID(), in hours: Double = 5) -> LiveActivityRecord.Entry {
        .init(commitmentID: id, deadline: now.addingTimeInterval(hours * 3_600))
    }

    @Test("A dismissed one stays away until its deadline changes, also after a relaunch")
    func dismissed() throws {
        let shown = entry()
        var record = LiveActivityRecord()
        record.noteShown(shown)
        record.noteState(present: [], isAllowed: true, now: now)
        record = try JSONDecoder().decode(LiveActivityRecord.self, from: JSONEncoder().encode(record))
        #expect(!record.allows(shown))
        #expect(record.allows(entry(shown.commitmentID, in: 30)))
        #expect(record.allows(entry()))
    }

    @Test("One that is still there, or that the app or Settings ended, was not dismissed")
    func otherEndings() {
        let shown = entry()
        var record = LiveActivityRecord()
        record.noteShown(shown)
        record.noteState(present: [shown.commitmentID], isAllowed: true, now: now)
        #expect(record.allows(shown))

        record.noteShown(nil)
        record.noteState(present: [], isAllowed: true, now: now)
        #expect(record.allows(shown))

        record.noteShown(shown)
        record.noteState(present: [], isAllowed: false, now: now)
        record.noteState(present: [], isAllowed: true, now: now)
        #expect(record.allows(shown))
    }

    @Test("Old ones are forgotten")
    func pruning() {
        var record = LiveActivityRecord()
        record.noteShown(entry())
        record.noteState(present: [], isAllowed: true, now: now)
        #expect(record.dismissed.count == 1)
        record.noteState(present: [], isAllowed: true, now: now.addingTimeInterval(9 * 24 * 3_600))
        #expect(record.dismissed.isEmpty)
    }
}
