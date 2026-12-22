import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

@Suite("Sync")
struct SyncRulesTests {
    private let early = Clock.date(2026, 3, 1)
    private let late = Clock.date(2026, 3, 2)

    private func merge(
        _ local: SyncRules.LocalState?, tombstone: Bool = false, remote: Date, deleted: Date? = nil
    ) -> SyncRules.Decision {
        SyncRules.merge(local: local, hasLocalTombstone: tombstone, remoteUpdatedAt: remote, remoteDeletedAt: deleted)
    }

    @Test("Insert")
    func insert() {
        #expect(merge(nil, remote: late) == .insert)
    }

    @Test("Update: a clean row takes the remote version")
    func update() {
        #expect(merge(.init(isDirty: false, updatedAt: late), remote: early) == .takeRemote)
    }

    @Test("Delete: tombstones win and nothing is resurrected")
    func delete() {
        #expect(merge(.init(isDirty: false, updatedAt: early), remote: late, deleted: late) == .deleteLocal)
        #expect(merge(.init(isDirty: true, updatedAt: late), remote: early, deleted: early) == .deleteLocal)
        #expect(merge(nil, remote: late, deleted: late) == .ignore)
        #expect(merge(nil, tombstone: true, remote: late) == .ignore)
    }

    @Test("Conflict: the newer edit wins")
    func conflict() {
        #expect(merge(.init(isDirty: true, updatedAt: late), remote: early) == .keepLocal)
        #expect(merge(.init(isDirty: true, updatedAt: early), remote: late) == .takeRemote)
        #expect(merge(.init(isDirty: true, updatedAt: late), remote: late) == .takeRemote)
    }

    @Test("A version this device already has never replaces a later edit")
    func alreadySeen() {
        let edited = SyncRules.LocalState(isDirty: true, updatedAt: early, lastSyncedAt: late)
        #expect(merge(edited, remote: late) == .keepLocal)
        #expect(merge(edited, remote: late.addingTimeInterval(1)) == .takeRemote)
        #expect(merge(edited, remote: late, deleted: late) == .deleteLocal)
    }

    @Test("Another account never receives an id the previous one may own")
    func accountChange() {
        func change(previous: Bool, synced: Bool, dirty: Bool) -> SyncRules.AccountChange {
            SyncRules.accountChange(hasPreviousAccount: previous, wasSynced: synced, isDirty: dirty)
        }
        #expect(change(previous: true, synced: true, dirty: false) == .remove)
        #expect(change(previous: true, synced: true, dirty: true) == .renewID)
        // Its upload may have arrived although the answer was lost.
        #expect(change(previous: true, synced: false, dirty: true) == .renewID)
        #expect(change(previous: false, synced: false, dirty: true) == .keep)
    }

    @Test("Dirty flag survives an edit made during the upload")
    func dirtyFlag() {
        #expect(SyncRules.clearsDirtyFlag(sentUpdatedAt: early, currentUpdatedAt: early))
        #expect(!SyncRules.clearsDirtyFlag(sentUpdatedAt: early, currentUpdatedAt: late))
    }

    @Test("Cursor moves with merged pages only")
    func cursor() {
        #expect(SyncRules.advance(nil, mergedPage: []) == nil)
        #expect(SyncRules.advance(nil, mergedPage: [early, late])?.updatedAt == late)
        #expect(SyncRules.advance(.init(updatedAt: late), mergedPage: [early])?.updatedAt == late)
        #expect(SyncRules.hasNextPage(received: 500))
        #expect(!SyncRules.hasNextPage(received: 499))
    }

    @Test("Purged ids are looked for from the older of the two pulls")
    func purgeCursor() {
        let (old, new) = (SyncRules.Cursor(updatedAt: early), SyncRules.Cursor(updatedAt: late))
        #expect(SyncRules.purgeCursor(new, old) == old)
        #expect(SyncRules.purgeCursor(nil, new) == new)
        #expect(SyncRules.purgeCursor(nil, nil) == nil)
    }

    @Test("Pull query")
    func query() throws {
        let cursor = SyncRules.Cursor(updatedAt: try #require(WireDate.date("2026-03-25T10:00:05Z")))
        var components = URLComponents()
        components.queryItems = SyncRules.pullQuery(table: "commitments", cursor: cursor, offset: 500)
        let query = try #require(components.query)
        #expect(query.contains("updated_at=gt.2026-03-25T09:59:05.000Z"))
        #expect(query.contains("order=updated_at.asc,id.asc"))
        #expect(query.contains("limit=500"))
        #expect(query.contains("offset=500"))
        #expect(!query.contains("deleted_at"))
    }

    @Test("Push body names every nullable column and leaves the server's columns out")
    func pushBody() throws {
        let id = try #require(UUID(uuidString: "0B7E4E3A-9A53-4C1C-8F0B-2F5B1E6B7C11"))
        let record = CommitmentRecord(
            id: id, entityName: " ", summary: "Refund", fullText: "", deadline: nil, dollarAmount: nil,
            status: .overdue, confidence: 85, aiReasoning: nil, source: .shareSheet, category: .purchases,
            screenshotDate: nil, notes: nil, customStatusLabel: nil, createdAt: Clock.reference, deletedAt: nil
        )
        let body = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode([record])) as? [[String: Any]])[0]
        #expect(body["id"] as? String == "0b7e4e3a-9a53-4c1c-8f0b-2f5b1e6b7c11")
        #expect(body["source"] as? String == "share_sheet")
        #expect(body["confidence"] as? Int == 10)
        #expect(body["entity_name"] as? String == OnDeviceParser.unknownCounterparty)
        for column in [
            "deadline", "dollar_amount", "ai_reasoning", "screenshot_date", "notes", "custom_status_label", "deleted_at",
        ] {
            #expect(body[column] is NSNull, "\(column) must be sent as null")
        }
        #expect(body["user_id"] == nil)
        #expect(body["updated_at"] == nil)
    }

    @Test("Reads a row the way Postgres writes it")
    func pullRow() throws {
        let json = """
        [{"id":"0b7e4e3a-9a53-4c1c-8f0b-2f5b1e6b7c11","user_id":"11111111-1111-1111-1111-111111111111",
          "entity_name":"Acme","summary":"Refund","full_text":"We will refund you","deadline":"2026-03-28T16:00:00+00:00",
          "dollar_amount":19.99,"status":"disputed","confidence":8,"ai_reasoning":null,"source":"share_sheet",
          "category":"purchases","screenshot_date":null,"notes":null,"custom_status_label":null,"workflow_id":null,
          "created_at":"2026-03-25T10:00:00.123456+00:00","updated_at":"2026-03-25T10:00:00.123456+00:00","deleted_at":null}]
        """
        let row = try #require(JSONDecoder().decode([CommitmentRecord].self, from: Data(json.utf8)).first)
        #expect(row.source == .shareSheet)
        #expect(row.status == .disputed)
        #expect(row.dollarAmount == Decimal(string: "19.99"))
        #expect(row.deadline == WireDate.date("2026-03-28T16:00:00Z"))
        let stamp = try #require(row.updatedAt)
        #expect(abs(stamp.timeIntervalSince1970 - 1_774_432_800.123456) < 0.001)
    }

    @Test("Row survives a round trip")
    func roundTrip() throws {
        let record = CommitmentRecord(
            id: UUID(), entityName: "Acme", summary: "Pay", fullText: "Pay me", deadline: Clock.date(2026, 3, 28),
            dollarAmount: Decimal(string: "0.1"), status: .fulfilled, confidence: 7, aiReasoning: "Why", source: .auto,
            category: .freelance, screenshotDate: Clock.date(2026, 3, 1), notes: "n", customStatusLabel: "Paid",
            createdAt: Clock.date(2026, 2, 1), deletedAt: Clock.date(2026, 3, 2)
        )
        let decoded = try JSONDecoder().decode(CommitmentRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded == record)

        let entity = EntityRecord(id: UUID(), name: "Acme", createdAt: Clock.date(2026, 2, 1), deletedAt: nil)
        #expect(try JSONDecoder().decode(EntityRecord.self, from: JSONEncoder().encode(entity)) == entity)
    }

    @Test("Timestamps", arguments: [
        ("2026-03-25T10:00:00Z", 0.0), ("2026-03-25T10:00:00.5Z", 0.5), ("2026-03-25 12:00:00+02", 0),
        ("2026-03-25T04:30:00-05:30", 0),
    ])
    func timestamps(_ text: String, _ fraction: Double) throws {
        let date = try #require(WireDate.date(text))
        #expect(abs(date.timeIntervalSince1970 - 1_774_432_800 - fraction) < 0.0001)
    }

    @Test("Bad timestamps are refused", arguments: ["", "2026-03-25", "yesterday"])
    func badTimestamps(_ text: String) {
        #expect(WireDate.date(text) == nil)
    }
}

@Suite("Watch, links and scanning")
struct SurfaceRulesTests {
    private func item(_ status: CommitmentStatus, _ deadline: Date?) -> WatchSnapshot.Item {
        .init(id: UUID(), entityName: "Acme", summary: "Pay", deadline: deadline, dollarAmount: 5, status: status)
    }

    @Test("Snapshot keeps open items, most urgent first, and counts all of them")
    func snapshot() throws {
        let overdue = item(.overdue, Clock.date(2026, 3, 1))
        let soon = item(.pending, Clock.date(2026, 3, 12))
        let undated = item(.pending, nil)
        let all = [undated, soon, item(.fulfilled, nil), overdue]
        let snapshot = WatchSnapshot(all: all, now: Clock.reference, calendar: Clock.calendar)
        #expect(snapshot.items.map(\.id) == [overdue.id, soon.id, undated.id])
        #expect(snapshot.openCount == 3)
        #expect(snapshot.overdueCount == 1)

        let many = (0..<100).map { _ in item(.pending, nil) }
        let capped = WatchSnapshot(all: many, now: Clock.reference, calendar: Clock.calendar)
        #expect(capped.items.count == WatchSnapshot.itemLimit)
        #expect(capped.openCount == 100)

        let message = try WatchMessage.dictionary(snapshot)
        #expect(WatchMessage.snapshot(in: message) == snapshot)
        #expect(WatchMessage.snapshot(in: ["snapshot": "junk"]) == nil)
    }

    @Test("The watch counts an item as overdue once its day has passed")
    func overdueLater() {
        let due = item(.pending, Clock.date(2026, 3, 12))
        let snapshot = WatchSnapshot(all: [due], now: Clock.reference, calendar: Clock.calendar)
        #expect(snapshot.overdueCount(at: Clock.date(2026, 3, 12, 23), calendar: Clock.calendar) == 0)
        #expect(snapshot.overdueCount(at: Clock.date(2026, 3, 13, 0), calendar: Clock.calendar) == 1)
    }

    @Test("The watch keeps the last snapshot")
    func snapshotStore() throws {
        let store = WatchSnapshotStore(suiteName: "watch-tests-\(UUID().uuidString)")
        #expect(store.load() == nil)
        // Whole seconds, so the comparison doesn't depend on JSON precision.
        let snapshot = WatchSnapshot(all: [item(.pending, nil)], now: Clock.reference, calendar: Clock.calendar)
        store.save(snapshot)
        #expect(store.load() == snapshot)
    }

    @Test("Fulfilling removes the item until the phone confirms")
    func fulfil() throws {
        let overdue = item(.overdue, Clock.date(2026, 3, 1))
        let snapshot = WatchSnapshot(all: [overdue, item(.pending, nil)], now: Clock.reference, calendar: Clock.calendar)
        let after = snapshot.removing(overdue.id, now: Clock.reference)
        #expect(after.openCount == 1)
        #expect(after.overdueCount == 0)
        #expect(after.removing(UUID()) == after)

        let command = WatchCommand(action: .fulfill, commitmentID: overdue.id, issuedAt: Clock.reference)
        #expect(WatchMessage.command(in: try WatchMessage.dictionary(command)) == command)
    }

    @Test("Deep links")
    func links() throws {
        let id = try #require(UUID(uuidString: "0B7E4E3A-9A53-4C1C-8F0B-2F5B1E6B7C11"))
        func link(_ text: String) -> DeepLink? { URL(string: text).flatMap(DeepLink.init(url:)) }
        #expect(link("seddly://commitment/\(id.uuidString)") == .commitment(id))
        #expect(DeepLink.url(forCommitment: id).flatMap(DeepLink.init(url:)) == .commitment(id))
        let short = try #require(link("https://seddly.com/c/0b7e4e3a"))
        #expect(short == .commitmentPrefix("0b7e4e3a"))
        #expect(short.matches(id))
        #expect(!short.matches(UUID()))
        #expect(link("seddly://review") == .reviewQueue)
        for bad in [
            "https://evil.example/c/0b7e4e3a", "http://seddly.com/c/0b7e4e3a", "seddly://commitment/xyz",
            "https://seddly.com/c/", "https://seddly.com/pricing", "seddly://unknown",
        ] {
            #expect(link(bad) == nil, "\(bad)")
        }
    }

    @Test("Scan cursor stops at the first screenshot not recorded")
    func scanCursor() {
        let items = (1...5).map { ScanCursor.Item(id: "\($0)", createdAt: Clock.date(2026, 3, $0)) }
        #expect(ScanCursor.batches(items.reversed()) == [items])
        let many = (0...ScanCursor.batchSize).map { ScanCursor.Item(id: "\($0)", createdAt: Clock.reference) }
        #expect(ScanCursor.batches(many).map(\.count) == [ScanCursor.batchSize, 1])
        #expect(ScanCursor.batches([]).isEmpty)
        #expect(ScanCursor.advance(from: nil, items: items, recorded: ["1", "2", "4"]) == Clock.date(2026, 3, 2))
        #expect(ScanCursor.advance(from: nil, items: items, recorded: []) == nil)
        #expect(ScanCursor.advance(from: Clock.date(2026, 3, 3), items: items, recorded: ["1"]) == Clock.date(2026, 3, 3))
        let everything = Set(items.map(\.id))
        #expect(ScanCursor.advance(from: nil, items: items, recorded: everything) == Clock.date(2026, 3, 5))
    }
}
