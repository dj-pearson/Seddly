import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("Commitment store")
struct CommitmentStoreTests {
    private let context: ModelContext
    private let store = CommitmentStore { nil }

    init() throws { context = try TestStore.context() }

    private func draft(_ name: String, deadline: Date? = nil) -> CommitmentDraft {
        CommitmentDraft(entityName: name, summary: "Pay", fullText: "Pay", deadline: deadline, source: .manual)
    }

    @Test("Spellings of one name share an entity")
    func entityReuse() throws {
        try store.add([draft("Acme"), draft("  ACME ")], in: context)
        let entities = try context.fetch(FetchDescriptor<LocalEntity>())
        #expect(entities.count == 1)
        #expect(entities.first?.commitments.count == 2)
    }

    @Test("An unknown sender is not a person")
    func unknownSender() throws {
        let commitment = try store.add(draft(" "), in: context)
        #expect(commitment.entityName == OnDeviceParser.unknownCounterparty)
        #expect(commitment.person == nil)
    }

    @Test("Widgets reload only when what they show changes")
    func widgetReloads() throws {
        let commitment = try store.add(draft("Acme"), in: context)
        var reloads = 0
        let count = { reloads += 1 }
        // The save above already reloaded for this content.
        #expect(!store.reloadWidgetsIfChanged(in: context, reload: count))

        commitment.notes = "Called them"
        try context.save()
        #expect(!store.reloadWidgetsIfChanged(in: context, reload: count))

        commitment.summary = "Pay the invoice"
        try context.save()
        #expect(store.reloadWidgetsIfChanged(in: context, reload: count))
        #expect(!store.reloadWidgetsIfChanged(in: context, reload: count))
        #expect(reloads == 1)
    }

    @Test("Moving the deadline moves the status with it")
    func deadlineChange() throws {
        let commitment = try store.add(draft("Acme", deadline: TestStore.days(-3)), in: context)
        #expect(commitment.status == .overdue)
        store.update(commitment) { $0.deadline = TestStore.days(3) }
        #expect(commitment.status == .pending)
    }

    @Test("Removing the deadline of a missed item makes it pending again")
    func deadlineRemoval() throws {
        let commitment = try store.add(draft("Acme", deadline: TestStore.days(-3)), in: context)
        try store.edit(commitment) { $0.deadline = nil }
        #expect(commitment.status == .pending)
    }

    @Test("Correcting the name moves the item to that person")
    func nameChange() throws {
        let commitment = try store.add(draft("Acme"), in: context)
        store.update(commitment) { $0.entityName = "Dana" }
        #expect(commitment.person?.name == "Dana")
        #expect(commitment.isDirty)
    }

    @Test("Time passing is not an edit")
    func timePassing() throws {
        let commitment = try store.add(draft("Acme", deadline: .now), in: context)
        commitment.isDirty = false
        commitment.snoozedUntil = TestStore.days(1)
        try context.save()

        let overdue = store.refreshTimeDependentState(in: context, now: TestStore.days(2))
        #expect(overdue == 1)
        #expect(commitment.status == .overdue)
        #expect(commitment.snoozedUntil == nil)
        #expect(commitment.isDirty == false)
    }

    @Test("Every kind of change is announced")
    func announcements() throws {
        var changes = 0
        store.didSave = { _, _ in changes += 1 }
        let commitment = try store.add(draft("Acme"), in: context)
        store.update(commitment) { $0.notes = "Called" }
        store.finish([commitment], as: .fulfilled)
        try store.delete([commitment], in: context)
        #expect(changes == 4)
    }

    @Test("Merging moves the commitments and removes the duplicate")
    func merge() throws {
        let first = try store.add(draft("Acme"), in: context)
        let second = try store.add(draft("Acme Corp"), in: context)
        let primary = try #require(first.person)
        let duplicate = try #require(second.person)
        try store.mergeEntities([duplicate], into: primary)
        #expect(second.entityName == "Acme")
        #expect(second.person?.id == primary.id)
        #expect(try context.fetchCount(FetchDescriptor<LocalEntity>()) == 1)
    }

    @Test("Reminders cover open commitments only, overdue ones included")
    func reminderSnapshots() throws {
        try store.add(draft("Late", deadline: TestStore.days(-1)), in: context)
        try store.add(draft("Soon", deadline: TestStore.days(4)), in: context)
        let done = try store.add(draft("Done", deadline: TestStore.days(4)), in: context)
        store.finish([done], as: .fulfilled)
        #expect(CommitmentStore.reminderSnapshots(in: context).map(\.entityName) == ["Late", "Soon"])
    }
}

@Suite("Reminders")
struct ReminderSchedulerTests {
    private func item(_ status: CommitmentStatus, inDays days: Int?) -> ReminderSnapshot {
        ReminderSnapshot(
            id: UUID(), entityName: "Acme", summary: "Pay", status: status,
            deadline: days.map { DeadlineRules.normalized(TestStore.days($0)) }
        )
    }

    @Test("One reminder before the deadline and one after")
    func planned() {
        let commitment = item(.pending, inDays: 5)
        let requests = ReminderScheduler.requests(for: [commitment])
        #expect(requests.map(\.identifier) == [
            ReminderScheduler.Identifier.approaching + commitment.id.uuidString,
            ReminderScheduler.Identifier.overdue + commitment.id.uuidString,
        ])
        #expect(requests.allSatisfy { $0.fireDate > .now })
    }

    @Test("Nothing for settled items or items without a deadline")
    func notPlanned() {
        #expect(ReminderScheduler.requests(for: [
            item(.fulfilled, inDays: 5), item(.dismissed, inDays: 5), item(.pending, inDays: nil),
        ]).isEmpty)
    }

    @Test("A reminder the user cancelled stays cancelled")
    func muted() {
        let commitment = item(.pending, inDays: 5)
        let muted = ReminderScheduler.Identifier.approaching + commitment.id.uuidString
        let requests = ReminderScheduler.requests(for: [commitment], muted: [muted])
        #expect(requests.map(\.identifier) == [ReminderScheduler.Identifier.overdue + commitment.id.uuidString])
    }

    @Test("Never more than iOS keeps, counting those set by hand")
    func limit() {
        let many = (0 ..< 80).map { _ in item(.pending, inDays: 5) }
        #expect(ReminderScheduler.requests(for: many).count == ReminderScheduler.maximumScheduled)
        for customs in [0, 12, 40, 70] {
            let limit = ReminderScheduler.capacity(customReminders: customs)
            #expect(ReminderScheduler.requests(for: many, limit: limit).count == limit)
            #expect(limit == 0 || limit + customs <= 62)
        }
    }

    @Test("A reminder set by hand must be in the future")
    func customInThePast() throws {
        let now = Date.now
        let id = ReminderScheduler.Identifier.custom + UUID().uuidString
        for date in [now.addingTimeInterval(-3_600), now, now.addingTimeInterval(30)] {
            #expect(throws: ReminderScheduler.CustomReminderError.inThePast) {
                try ReminderScheduler.makeRoom(forCustom: id, at: date, pending: [], now: now)
            }
        }
        #expect(try ReminderScheduler.makeRoom(forCustom: id, at: now.addingTimeInterval(3_600), pending: [], now: now).isEmpty)
    }

    @Test("A reminder set by hand pushes out the latest deadline reminders, never the digest")
    func customCapacity() throws {
        let now = Date.now
        let id = ReminderScheduler.Identifier.custom + UUID().uuidString
        let later = now.addingTimeInterval(86_400)
        let deadlines = (0 ..< ReminderScheduler.sharedCapacity).map {
            ReminderScheduler.Pending(
                identifier: ReminderScheduler.Identifier.overdue + "\($0)", fireDate: now.addingTimeInterval(Double($0 + 1) * 3_600)
            )
        }
        let digest = ReminderScheduler.Pending(identifier: "daily-digest", fireDate: later)
        let removed = try ReminderScheduler.makeRoom(forCustom: id, at: later, pending: deadlines + [digest], now: now)
        #expect(removed == [deadlines.last?.identifier])

        // Replacing its own earlier reminder takes no extra place.
        let own = ReminderScheduler.Pending(identifier: id, fireDate: later)
        let replacing = try ReminderScheduler.makeRoom(
            forCustom: id, at: later, pending: Array(deadlines.dropLast()) + [own, digest], now: now
        )
        #expect(replacing.isEmpty)

        // Only reminders set by hand: nothing can give way.
        let customs = (0 ..< ReminderScheduler.sharedCapacity).map {
            ReminderScheduler.Pending(identifier: ReminderScheduler.Identifier.custom + "\($0)", fireDate: later)
        }
        #expect(throws: ReminderScheduler.CustomReminderError.full) {
            try ReminderScheduler.makeRoom(forCustom: id, at: later, pending: customs, now: now)
        }
        #expect(ReminderScheduler.sharedCapacity + ReminderScheduler.reservedForApp == 64)
    }

    @Test("With App Lock on, a reminder names nobody")
    func isPrivate() {
        let requests = ReminderScheduler.requests(for: [item(.pending, inDays: 5)], isPrivate: true)
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { !$0.body.contains("Acme") && !$0.body.contains("Pay") })
    }

    @Test("Reminders of settled items are removed, others of the user are kept")
    func stale() {
        let open = item(.pending, inDays: 5)
        let wanted = ReminderScheduler.requests(for: [open])
        let gone = UUID().uuidString
        let existing = wanted.map(\.identifier) + [
            ReminderScheduler.Identifier.overdue + gone,
            ReminderScheduler.Identifier.custom + gone,
            ReminderScheduler.Identifier.custom + open.id.uuidString,
        ]
        let stale = ReminderScheduler.staleIdentifiers(
            existing: existing, wanted: wanted, openIDs: [open.id.uuidString], isEnabled: true
        )
        #expect(Set(stale) == [
            ReminderScheduler.Identifier.overdue + gone, ReminderScheduler.Identifier.custom + gone,
        ])
    }
}
