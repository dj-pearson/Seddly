import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("Free plan and calendar in the store")
struct PlanLimitStoreTests {
    private let context: ModelContext
    private let store = CommitmentStore { 2 }

    init() throws { context = try TestStore.context() }

    private func draft(_ source: CommitmentSource = .shareSheet) -> CommitmentDraft {
        CommitmentDraft(
            entityName: "Acme", summary: "Pay", fullText: "Pay", deadline: TestStore.days(3), source: source
        )
    }

    @Test("A shared item over the limit waits for review and is kept once there is room")
    func shared() throws {
        let items = try store.add([draft(), draft(), draft()], in: context)
        #expect(items.map(\.isHeldByPlan) == [false, false, true])
        #expect(items[2].needsAIProcessing)
        #expect(CommitmentStore.openCommitments(in: context).count == 2)
        #expect(throws: PlanLimit.Reached(limit: 2)) { try store.keepReviewed(items[2]) }
        #expect(items[2].needsAIProcessing)

        store.finish([items[0]], as: .fulfilled)
        try store.keepReviewed(items[2])
        #expect(items[2].isActive && !items[2].isHeldByPlan)
    }

    @Test("Adding by hand and reopening need a free slot; finishing doesn't")
    func slots() throws {
        let items = try store.add([draft(.manual), draft(.manual)], in: context)
        #expect(throws: PlanLimit.Reached(limit: 2)) { try store.add(draft(.manual), in: context) }
        #expect(try context.fetchCount(FetchDescriptor<LocalCommitment>()) == 2)

        store.finish([items[0]], as: .dismissed)
        try store.add(draft(.manual), in: context)
        #expect(throws: PlanLimit.Reached(limit: 2)) { try store.setStatus(.pending, for: [items[0]]) }
        #expect(items[0].status == .dismissed)
        try store.setStatus(.disputed, for: [items[1]])
        #expect(items[1].status == .disputed)
    }

    private final class FakeCalendar: CalendarEvents {
        var events: Set<String> = []
        var error: (any Error)?

        func createEvent(for commitment: LocalCommitment) throws -> String {
            if let error { throw error }
            let id = UUID().uuidString
            events.insert(id)
            return id
        }

        func updateEvent(identifier: String, commitment: LocalCommitment) throws {
            if let error { throw error }
        }

        func removeEvent(identifier: String) throws {
            if let error { throw error }
            events.remove(identifier)
        }
    }

    @Test("Finishing removes the calendar event, and reopening brings it back")
    func calendar() throws {
        let events = FakeCalendar()
        let reconciler = CalendarReconciler(events: events)
        store.didSave = { context, _ in _ = reconciler.reconcile(in: context, reportsErrors: true) }
        let item = try store.add(draft(), in: context)
        item.linkCalendarEvent(try events.createEvent(for: item))

        store.finish([item], as: .fulfilled)
        #expect(events.events.isEmpty)
        #expect(item.calendarEventID == nil)

        try store.setStatus(.pending, for: [item])
        #expect(events.events == [item.calendarEventID])
    }

    @Test("A calendar that refuses is reported once and tried again")
    func calendarFailure() throws {
        let events = FakeCalendar()
        let reconciler = CalendarReconciler(events: events)
        let item = try store.add(draft(), in: context)
        item.linkCalendarEvent(try events.createEvent(for: item))
        store.finish([item], as: .fulfilled)

        events.error = CocoaError(.fileWriteNoPermission)
        #expect(reconciler.reconcile(in: context, reportsErrors: true) != nil)
        #expect(reconciler.reconcile(in: context, reportsErrors: true) == nil)
        #expect(item.calendarEventID != nil)

        events.error = nil
        #expect(reconciler.reconcile(in: context, reportsErrors: true) == nil)
        #expect(events.events.isEmpty)
    }
}
