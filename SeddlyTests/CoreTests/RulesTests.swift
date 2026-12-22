import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

@Suite("Deadline rules")
struct DeadlineRulesTests {
    private let calendar = Clock.calendar
    private let due = Clock.date(2026, 3, 10, 0, 0)

    @Test("A date-only deadline is overdue only after that day ends")
    func overdueAfterEndOfDay() {
        func overdue(_ now: Date) -> Bool {
            DeadlineRules.isOverdue(status: .pending, deadline: due, now: now, calendar: calendar)
        }
        #expect(!overdue(Clock.date(2026, 3, 10, 0, 1)))
        #expect(!overdue(Clock.date(2026, 3, 10, 23, 59)))
        #expect(overdue(Clock.date(2026, 3, 11, 0, 0)))
    }

    @Test("An item marked overdue stays open, overdue and urgent")
    func overdueStaysVisible() {
        #expect(CommitmentStatus.overdue.isOpen)
        let now = Clock.date(2026, 3, 20)
        #expect(DeadlineRules.isOverdue(status: .overdue, deadline: due, now: now, calendar: calendar))
        #expect(DeadlineRules.urgency(status: .overdue, deadline: due, now: now, calendar: calendar) == .overdue)
    }

    @Test("Closed items are never overdue", arguments: [CommitmentStatus.fulfilled, .disputed, .dismissed])
    func closed(_ status: CommitmentStatus) {
        let now = Clock.date(2026, 4, 1)
        #expect(!status.isOpen)
        #expect(!DeadlineRules.isOverdue(status: status, deadline: due, now: now, calendar: calendar))
        #expect(DeadlineRules.urgency(status: status, deadline: due, now: now, calendar: calendar) == .none)
        #expect(DeadlineRules.reconciledStatus(status: status, deadline: due, now: now, calendar: calendar) == status)
    }

    @Test("Moving the deadline forward reopens an overdue item")
    func reconcile() {
        let now = Clock.date(2026, 3, 12)
        #expect(DeadlineRules.reconciledStatus(status: .pending, deadline: due, now: now, calendar: calendar) == .overdue)
        let later = Clock.date(2026, 3, 30)
        #expect(DeadlineRules.reconciledStatus(status: .overdue, deadline: later, now: now, calendar: calendar) == .pending)
        #expect(DeadlineRules.reconciledStatus(status: .overdue, deadline: nil, now: now, calendar: calendar) == .overdue)
    }

    @Test("Urgency window")
    func urgency() {
        let now = Clock.date(2026, 3, 4, 23, 0)
        #expect(DeadlineRules.urgency(status: .pending, deadline: due, now: now, calendar: calendar) == .approaching)
        #expect(DeadlineRules.urgency(status: .pending, deadline: Clock.date(2026, 3, 11), now: now, calendar: calendar) == .safe)
        #expect(DeadlineRules.urgency(status: .pending, deadline: nil, now: now, calendar: calendar) == .none)
    }

    @Test("Reminders fire the morning before and the morning after")
    func reminders() {
        let plan = DeadlineRules.reminderPlan(
            status: .pending, deadline: due, now: Clock.date(2026, 3, 1), calendar: calendar
        )
        #expect(plan.approaching == Clock.date(2026, 3, 9, 9))
        #expect(plan.overdue == Clock.date(2026, 3, 11, 9))

        let late = DeadlineRules.reminderPlan(
            status: .pending, deadline: due, now: Clock.date(2026, 3, 10, 8), calendar: calendar
        )
        #expect(late.approaching == nil)
        #expect(late.overdue != nil)

        let closed = DeadlineRules.reminderPlan(
            status: .fulfilled, deadline: due, now: Clock.date(2026, 3, 1), calendar: calendar
        )
        #expect(closed == .init())
    }

    @Test("Days are counted on the calendar across a clock change")
    func daylightSaving() {
        // US clocks go forward on 8 March 2026.
        #expect(DeadlineRules.daysUntil(Clock.date(2026, 3, 9, 1), now: Clock.date(2026, 3, 7, 23), calendar: calendar) == 2)
    }
}

@Suite("Entities and scores")
struct EntityRulesTests {
    @Test("Keys ignore case, accents and spacing only")
    func keys() {
        #expect(EntityMatcher.key("  José   GARCIA ") == EntityMatcher.key("jose garcia"))
        #expect(EntityMatcher.key("Jo") != EntityMatcher.key("Jose"))
    }

    @Test("Empty names do not crash and never match")
    func empty() {
        #expect(EntityMatcher.editDistance("", "") == 0)
        #expect(EntityMatcher.editDistance("", "abc") == 3)
        #expect(EntityMatcher.editDistance("kitten", "sitting") == 3)
        #expect(EntityMatcher.similarity("", "Acme") == 0)
        #expect(EntityMatcher.groups(names: ["", "", " "]).isEmpty)
        #expect(EntityMatcher.groups(names: []).isEmpty)
    }

    @Test("Suggests likely duplicates")
    func suggestions() {
        let groups = EntityMatcher.groups(names: ["John", "John from Acme", "Completely Different"])
        #expect(groups.map(\.primary) == [0])
        #expect(groups.first?.duplicates == [1])
        #expect(EntityMatcher.groups(names: ["Alice", "Bob", "Charlie"]).isEmpty)
    }

    @Test("No score until something was kept or missed")
    func scores() {
        #expect(AccountabilityScore(fulfilled: 0, overdue: 0).value == nil)
        #expect(AccountabilityScore(fulfilled: 0, overdue: 0).grade == nil)
        #expect(AccountabilityScore(fulfilled: 3, overdue: 0).value == 100)
        #expect(AccountabilityScore(fulfilled: 1, overdue: 1).value == 35)
        #expect(AccountabilityScore(fulfilled: 0, overdue: 2).value == 0)
        #expect(AccountabilityScore(fulfilled: 9, overdue: 1).grade == "B")
    }
}
