import Foundation
import Observation
import SwiftData
import WidgetKit

/// Values for a new commitment, whatever produced it.
struct CommitmentDraft: Sendable {
    var entityName: String
    var summary: String
    var fullText: String
    var deadline: Date?
    var dollarAmount: Decimal?
    var confidence = 0
    var reasoning: String?
    var source: CommitmentSource
    var type: CommitmentType?
    var category: CommitmentCategory = .uncategorized
    var screenshotAssetID: String?
    var screenshotDate: Date?
    var notes: String?
    var phone: String?
    var needsReview = false
}

extension CommitmentDraft {
    /// From on-device detection. Unclear results wait for the user's review.
    init(_ parsed: ParsedCommitment, text: String, capturedAt: Date, source: CommitmentSource, assetID: String?) {
        self.init(
            entityName: parsed.counterparty ?? OnDeviceParser.unknownCounterparty,
            summary: parsed.summary,
            fullText: text,
            deadline: parsed.deadline,
            dollarAmount: parsed.dollarAmount,
            confidence: parsed.confidence,
            reasoning: parsed.explanation,
            source: source,
            type: parsed.type,
            screenshotAssetID: assetID,
            screenshotDate: capturedAt,
            phone: parsed.phone,
            needsReview: parsed.counterparty == nil || parsed.confidence < 7
        )
    }
}

/// The only place that changes the ledger.
///
/// A change has to reach the store, the sync queue, reminders, widgets and the
/// watch. Routing every create, edit, status change and delete through here
/// means none of them can be forgotten by a screen, an intent or an extension.
@MainActor
@Observable
final class CommitmentStore {
    static let shared = CommitmentStore()

    /// Set when a change could not be written. The root view shows it.
    var saveErrorMessage: String?

    enum Change: Sendable {
        /// Made here, so it has to be uploaded.
        case local
        /// Merged from the server, or derived from the date.
        case derived
    }

    /// Work only the app can do (watch, Live Activity, sync). Extensions leave
    /// it empty and the app catches up when it next runs.
    @ObservationIgnored var didSave: @MainActor (ModelContext, Change) -> Void = { _, _ in }

    @ObservationIgnored private var reminders: Task<Void, Never>?
    @ObservationIgnored private let activeLimit: () -> Int?

    /// - Parameter activeLimit: how many active commitments the plan allows. The
    ///   default works in extensions too, which don't run StoreKit.
    init(activeLimit: @escaping () -> Int? = { (AppGroupDefaults.lastKnownTier ?? .free).activeLimit }) {
        self.activeLimit = activeLimit
    }

    // MARK: - Plan limit

    private func hasRoom(for count: Int = 1, in context: ModelContext) throws -> Bool {
        guard let limit = activeLimit() else { return true }
        let (fulfilled, dismissed) = (CommitmentStatus.fulfilled.rawValue, CommitmentStatus.dismissed.rawValue)
        let active = try context.fetchCount(FetchDescriptor<LocalCommitment>(predicate: #Predicate {
            $0.statusRaw != fulfilled && $0.statusRaw != dismissed && !$0.needsAIProcessing
        }))
        return PlanLimit.hasRoom(active: active, adding: count, limit: limit)
    }

    private func requireRoom(for count: Int = 1, in context: ModelContext?) throws {
        guard let context, let limit = activeLimit(), try !hasRoom(for: count, in: context) else { return }
        throw PlanLimit.Reached(limit: limit)
    }

    // MARK: - Create

    /// Throws `PlanLimit.Reached` when the user adds one by hand without a free
    /// slot. Found and shared ones are kept for review instead.
    @discardableResult
    func add(_ draft: CommitmentDraft, in context: ModelContext) throws -> LocalCommitment {
        try add([draft], in: context)[0]
    }

    /// Adds several at once with one save.
    @discardableResult
    func add(_ drafts: [CommitmentDraft], in context: ModelContext) throws -> [LocalCommitment] {
        guard !drafts.isEmpty else { return [] }
        let commitments: [LocalCommitment]
        do {
            commitments = try drafts.map { try insert($0, in: context) }
        } catch {
            // All or none, also of what the caller inserted with them.
            context.rollback()
            throw error
        }
        try save(context)
        return commitments
    }

    private func insert(_ draft: CommitmentDraft, in context: ModelContext) throws -> LocalCommitment {
        if draft.source == .manual, !draft.needsReview { try requireRoom(in: context) }
        let isHeld = try !draft.needsReview && !hasRoom(in: context)
        let name = draft.entityName.trimmingCharacters(in: .whitespacesAndNewlines)
        let commitment = LocalCommitment(
            entityName: name.isEmpty ? OnDeviceParser.unknownCounterparty : name,
            summary: draft.summary,
            fullText: draft.fullText,
            deadline: draft.deadline.map { DeadlineRules.normalized($0) },
            dollarAmount: draft.dollarAmount,
            confidenceScore: max(0, min(10, draft.confidence)),
            aiReasoning: draft.reasoning,
            source: draft.source,
            commitmentType: draft.type,
            screenshotAssetID: draft.screenshotAssetID,
            screenshotDate: draft.screenshotDate,
            notes: draft.notes,
            needsAIProcessing: draft.needsReview || isHeld
        )
        commitment.isHeldByPlan = isHeld
        commitment.category = draft.category
        commitment.counterpartyPhone = draft.phone
        commitment.status = DeadlineRules.reconciledStatus(status: .pending, deadline: commitment.deadline)
        commitment.isAddedByExtension = Bundle.main.bundlePath.hasSuffix(".appex")
        context.insert(commitment)
        linkEntity(of: commitment)
        return commitment
    }

    /// Finds the entity with this name, ignoring case and accents, or adds it.
    func entity(named name: String, in context: ModelContext) -> LocalEntity {
        let key = EntityMatcher.key(name)
        let existing = (try? context.fetch(FetchDescriptor<LocalEntity>())) ?? []
        if let match = existing.first(where: { EntityMatcher.key($0.name) == key }) { return match }
        let entity = LocalEntity(name: name)
        context.insert(entity)
        return entity
    }

    // MARK: - Change

    /// Applies `edit` and records it as a user change. A failure is reported by
    /// the root view.
    func update(_ commitments: [LocalCommitment], _ edit: (LocalCommitment) -> Void) {
        guard !commitments.isEmpty else { return }
        for commitment in commitments { apply(edit, to: commitment) }
        saveReportingErrors(commitments[0].modelContext)
    }

    /// The same for a form, which stays open and shows the error itself.
    func edit(_ commitment: LocalCommitment, _ edit: (LocalCommitment) -> Void) throws {
        guard let context = commitment.modelContext else { return }
        apply(edit, to: commitment)
        try save(context)
    }

    private func apply(_ edit: (LocalCommitment) -> Void, to commitment: LocalCommitment) {
        let (name, deadline) = (commitment.entityName, commitment.deadline)
        edit(commitment)
        if commitment.deadline != deadline { applyDeadline(to: commitment) }
        if commitment.entityName != name { linkEntity(of: commitment) }
        markChanged(commitment)
    }

    func update(_ commitment: LocalCommitment, _ edit: (LocalCommitment) -> Void) {
        update([commitment], edit)
    }

    /// Changes all or none. Throws `PlanLimit.Reached` when reopening needs more
    /// slots than the plan has left.
    func setStatus(_ status: CommitmentStatus, for commitments: [LocalCommitment]) throws {
        guard !status.isFinished else { return finish(commitments, as: status) }
        // Those in the review queue get their slot when the user keeps them.
        let reopened = commitments.filter { $0.status.isFinished && !$0.needsAIProcessing }.count
        if reopened > 0 { try requireRoom(for: reopened, in: commitments[0].modelContext) }
        update(commitments) { $0.status = DeadlineRules.reconciledStatus(status: status, deadline: $0.deadline) }
    }

    /// Fulfilled or dismissed. Never limited, and settles the review as well.
    func finish(_ commitments: [LocalCommitment], as status: CommitmentStatus) {
        update(commitments) {
            $0.status = status
            $0.needsAIProcessing = false
            $0.isHeldByPlan = false
        }
    }

    /// Moves an item from the review queue into the ledger.
    func keepReviewed(_ commitment: LocalCommitment) throws {
        if !commitment.status.isFinished { try requireRoom(in: commitment.modelContext) }
        try edit(commitment) {
            $0.needsAIProcessing = false
            $0.isHeldByPlan = false
        }
    }

    /// Snoozing only hides the item on this device, so it is not synced.
    func snooze(_ commitment: LocalCommitment, until date: Date?) {
        commitment.snoozedUntil = date
        saveReportingErrors(commitment.modelContext)
    }

    private func linkEntity(of commitment: LocalCommitment) {
        // "Unknown sender" is not a person: grouping by it would give a score
        // to nobody.
        guard let context = commitment.modelContext,
              commitment.entityName != OnDeviceParser.unknownCounterparty else {
            commitment.person = nil
            return
        }
        commitment.person = entity(named: commitment.entityName, in: context)
    }

    private func applyDeadline(to commitment: LocalCommitment) {
        commitment.deadline = commitment.deadline.map { DeadlineRules.normalized($0) }
        // Without a deadline nothing can be overdue any more.
        if commitment.deadline == nil, commitment.status == .overdue { commitment.status = .pending }
        commitment.status = DeadlineRules.reconciledStatus(status: commitment.status, deadline: commitment.deadline)
    }

    private func markChanged(_ commitment: LocalCommitment) {
        commitment.updatedAt = .now
        commitment.isDirty = true
        commitment.syncFailureRaw = nil
    }

    func renameEntity(_ entity: LocalEntity, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entity.name else { return }
        entity.name = trimmed
        entity.updatedAt = .now
        entity.isDirty = true
        for commitment in entity.commitments {
            commitment.entityName = trimmed
            markChanged(commitment)
        }
        saveReportingErrors(entity.modelContext)
    }

    func mergeEntities(_ duplicates: [LocalEntity], into primary: LocalEntity) throws {
        guard let context = primary.modelContext else { return }
        for duplicate in duplicates where duplicate.id != primary.id {
            for commitment in duplicate.commitments {
                commitment.person = primary
                commitment.entityName = primary.name
                markChanged(commitment)
            }
            addTombstone(for: duplicate, in: context)
            context.delete(duplicate)
        }
        primary.updatedAt = .now
        primary.isDirty = true
        try save(context)
    }

    // MARK: - Delete

    func delete(_ commitments: [LocalCommitment], in context: ModelContext) throws {
        for commitment in commitments {
            if commitment.lastSyncedAt != nil || AppGroupDefaults.isSyncActive {
                context.insert(SyncTombstone(recordID: commitment.id, table: .commitments, deletedAt: .now))
            }
            context.delete(commitment)
        }
        try save(context)
    }

    func addTombstone(for entity: LocalEntity, in context: ModelContext) {
        guard entity.lastSyncedAt != nil || AppGroupDefaults.isSyncActive else { return }
        context.insert(SyncTombstone(recordID: entity.id, table: .entities, deletedAt: .now))
    }

    /// Takes over what the Share Extension added since the app last ran.
    func adoptExtensionChanges(in context: ModelContext) {
        let added = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.isAddedByExtension })
        let queued = FetchDescriptor<ProcessingQueue>(predicate: #Predicate { $0.isAddedByExtension })
        let commitments = (try? context.fetch(added)) ?? []
        let rows = (try? context.fetch(queued)) ?? []
        guard !commitments.isEmpty || !rows.isEmpty else { return }
        for row in rows { row.isAddedByExtension = false }
        for commitment in commitments {
            commitment.isAddedByExtension = false
            // Set again so an entity this process already loaded lists it too.
            let entity = commitment.person
            commitment.person = nil
            commitment.person = entity
        }
        saveReportingErrors(context)
    }

    // MARK: - Time passing

    /// Moves commitments between pending and overdue as days go by, and wakes
    /// snoozes that ended. Every device works this out for itself, so it is not
    /// an edit: marking it dirty would let an idle device overwrite a newer
    /// "fulfilled" from another one.
    @discardableResult
    func refreshTimeDependentState(in context: ModelContext, now: Date = .now) -> Int {
        let pending = CommitmentStatus.pending.rawValue
        let overdue = CommitmentStatus.overdue.rawValue
        let descriptor = FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { $0.statusRaw == pending || $0.statusRaw == overdue }
        )
        let open = (try? context.fetch(descriptor)) ?? []
        for commitment in open {
            let status = DeadlineRules.reconciledStatus(status: commitment.status, deadline: commitment.deadline, now: now)
            if status != commitment.status { commitment.status = status }
            if let until = commitment.snoozedUntil, until <= now { commitment.snoozedUntil = nil }
        }
        // Not an edit, so nothing has to be uploaded.
        if context.hasChanges { saveReportingErrors(context, change: .derived) }
        return open.filter(\.isOverdue).count
    }

    // MARK: - After a change

    /// Writes and tells everyone. Also called by sync after merging.
    func save(_ context: ModelContext, change: Change = .local) throws {
        do {
            try context.save()
        } catch {
            AppLogger.general.error("Save failed: \(error.localizedDescription, privacy: .public)")
            context.rollback()
            throw error
        }
        publish(context, change: change)
    }

    private func saveReportingErrors(_ context: ModelContext?, change: Change = .local) {
        guard let context else { return }
        do {
            try save(context, change: change)
        } catch {
            saveErrorMessage = String(
                localized: "Your last change wasn't saved: \(error.localizedDescription) Free up some storage and try again."
            )
        }
    }

    /// Brings reminders, widgets and the watch in line with the store.
    func publish(_ context: ModelContext, change: Change) {
        reconcileReminders(in: context)
        reloadWidgetsIfChanged(in: context)
        didSave(context, change)
    }

    /// What the widget shows. The widget is reloaded only when this changes,
    /// because iOS budgets reloads and most saves don't touch it.
    struct WidgetSnapshot: Equatable, Sendable {
        struct Item: Equatable, Sendable {
            var id: UUID
            var entityName: String
            var summary: String
            var deadline: Date?
            var status: CommitmentStatus
        }

        var items: [Item]
        var isLocked: Bool
    }

    @ObservationIgnored private var lastWidgetSnapshot: WidgetSnapshot?

    static func widgetSnapshot(in context: ModelContext, isLocked: Bool = AppGroupDefaults.isAppLockOn) -> WidgetSnapshot {
        WidgetSnapshot(
            items: openCommitments(in: context).filter { !$0.isSnoozed }.map {
                .init(id: $0.id, entityName: $0.entityName, summary: $0.summary, deadline: $0.deadline, status: $0.status)
            },
            isLocked: isLocked
        )
    }

    /// Returns whether the widgets were asked to reload.
    @discardableResult
    func reloadWidgetsIfChanged(
        in context: ModelContext, reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) -> Bool {
        let snapshot = Self.widgetSnapshot(in: context)
        guard snapshot != lastWidgetSnapshot else { return false }
        lastWidgetSnapshot = snapshot
        reload()
        return true
    }

    func reconcileReminders(in context: ModelContext) {
        let snapshots = Self.reminderSnapshots(in: context)
        // In order, so that older data can't be scheduled last.
        let previous = reminders
        reminders = Task {
            await previous?.value
            await ReminderScheduler.shared.reconcile(snapshots)
        }
    }

    static func reminderSnapshots(in context: ModelContext) -> [ReminderSnapshot] {
        openCommitments(in: context).map {
            ReminderSnapshot(
                id: $0.id, entityName: $0.entityName, summary: $0.summary, status: $0.status, deadline: $0.deadline
            )
        }
    }

    /// The shared "open" query: pending plus overdue, soonest deadline first.
    /// Without those waiting for review, which nobody has confirmed yet.
    nonisolated static func openCommitments(in context: ModelContext) -> [LocalCommitment] {
        let pending = CommitmentStatus.pending.rawValue
        let overdue = CommitmentStatus.overdue.rawValue
        let descriptor = FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { ($0.statusRaw == pending || $0.statusRaw == overdue) && !$0.needsAIProcessing }
        )
        return ((try? context.fetch(descriptor)) ?? []).sorted {
            ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture)
        }
    }
}
