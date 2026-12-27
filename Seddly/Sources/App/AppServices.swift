import Foundation
import Observation
import SwiftData
import UIKit

/// Creates the services, connects them, and runs the work that belongs to the
/// app rather than to a screen. iPhone, iPad, background refresh and pushes all
/// use the same passes.
@MainActor
@Observable
final class AppServices {
    static let shared = AppServices()

    private(set) var container: ModelContainer
    /// Why the real store could not be opened. The app then runs on a
    /// temporary one and says so. Nothing that reads Photos, moves the scan
    /// cursor or syncs runs until the real store opens, which is tried again
    /// on every foreground pass.
    private(set) var storeProblem: SharedModelContainer.StoreError?

    let store = CommitmentStore.shared
    let account: AccountService
    let subscription: SubscriptionService
    let sync: SyncCoordinator
    let processing: ScreenshotProcessingService
    let links = DeepLinkRouter()

    /// Commitments found by the last pass, for a short notice in the ledger.
    private(set) var foundCount = 0

    let calendar: CalendarService
    @ObservationIgnored private let calendarReconciler: CalendarReconciler
    @ObservationIgnored private var watch: WatchConnectionService?
    @ObservationIgnored private var pass: Task<Void, Never>?
    @ObservationIgnored private var isLaunched = false
    /// Keeps passes from starting while everything is being deleted. Closing
    /// Apple's dialog makes the app active, which would start one.
    @ObservationIgnored private var isDeleting = false

    var context: ModelContext { container.mainContext }

    /// Sync runs for Pro+ users signed in with Apple.
    private var syncUserID: String? {
        guard subscription.isSyncEnabled, account.isSignedInForSync else { return nil }
        return account.identity?.userID
    }

    /// Someone signed in whose Pro+ ended can still delete from the server.
    private var deletionUserID: String? {
        guard !subscription.isSyncEnabled, account.isSignedInForSync else { return nil }
        return account.identity?.userID
    }

    private init() {
        #if DEBUG
        if LaunchArguments.isUITesting { UITestSupport.resetSettings() }
        #endif
        let opened = Self.openStore(SharedModelContainer.openForApp())
        container = opened.0
        storeProblem = opened.1

        let configuration = LaunchArguments.isUITesting ? nil : AppConfiguration.backend
        let auth = AuthService(configuration: configuration, secrets: KeychainStore())
        let account = AccountService(client: BackendClient(configuration: configuration, auth: auth))
        self.account = account
        subscription = SubscriptionService()
        let calendar = CalendarService()
        self.calendar = calendar
        calendarReconciler = CalendarReconciler(events: calendar)
        sync = SyncCoordinator(remote: account.client, store: CommitmentStore.shared)
        processing = ScreenshotProcessingService(
            store: CommitmentStore.shared,
            destination: configuration?.functionsURL.host ?? "Seddly",
            extract: { text, capturedAt in
                try await account.withEntitlement { try await $0.extractCommitments(from: text, capturedAt: capturedAt) }
            }
        )
        processing.isSuspended = storeProblem != nil
    }

    /// The real store, or a temporary one and the reason.
    static func openStore(
        _ result: Result<ModelContainer, any Error>
    ) -> (ModelContainer, SharedModelContainer.StoreError?) {
        switch result {
        case .success(let container):
            return (container, nil)
        case .failure(let error):
            do {
                return (
                    try SharedModelContainer.inMemory(),
                    error as? SharedModelContainer.StoreError ?? .cannotOpen(underlying: error)
                )
            } catch {
                // The schema itself is broken, which no user action can fix.
                fatalError("No store could be created: \(error)")
            }
        }
    }

    /// Tries the real store again. What was added to the temporary one is
    /// lost, as the banner said.
    private func retryOpeningStore() {
        guard storeProblem != nil else { return }
        let (container, problem) = Self.openStore(SharedModelContainer.openForApp())
        guard problem == nil else {
            AppLogger.general.error("Store still unavailable, staying on temporary storage")
            return
        }
        AppLogger.general.notice("Store opened on retry")
        self.container = container
        storeProblem = nil
        processing.isSuspended = false
        updateSyncActivation()
    }

    /// Connects everything. Runs once, before the first screen appears.
    func launch() {
        guard !isLaunched else { return }
        isLaunched = true
        AppConfiguration.reportMissingBackend()

        account.currentPurchase = { [subscription] in await subscription.currentPurchase() }
        account.identityDidChange = { [weak self] in
            guard let self else { return }
            if !self.account.isSignedInForSync { self.sync.stop() }
            self.updateSyncActivation()
        }
        subscription.entitlementsDidRefresh = { [weak self] in
            self?.updateSyncActivation()
            Task { await self?.account.presentPurchaseIfNeeded() }
        }
        store.didSave = { [weak self] context, change in self?.didSave(context, change) }

        let watch = WatchConnectionService(
            snapshot: { [weak self] in self?.watchSnapshot() ?? .empty },
            perform: { [weak self] command in self?.perform(command) }
        )
        watch.activate()
        self.watch = watch

        #if DEBUG
        if LaunchArguments.hasSampleData {
            do { try UITestSupport.addSamples(in: context, store: store) } catch { fatalError("No sample data: \(error)") }
        }
        if LaunchArguments.hasDemoData {
            do { try UITestSupport.addDemoData(in: context, store: store) } catch { fatalError("No demo data: \(error)") }
        }
        #endif

        subscription.start()
        Task {
            await account.load()
            await subscription.refresh()
        }
    }

    // MARK: - Passes

    /// Everything that has to happen when the app becomes active. Overlapping
    /// calls join the pass that is already running.
    func runForegroundPass() async {
        guard !isDeleting else { return }
        if let pass {
            let wasCancelled = pass.isCancelled
            await pass.value
            // The app came back while the cancelled pass was still stopping.
            // Another caller may already have started the next one.
            if wasCancelled { await runForegroundPass() }
            return
        }
        let task = Task {
            await self.foregroundPass()
            self.pass = nil
        }
        pass = task
        await task.value
    }

    /// Stops between two items when the app leaves the foreground. What isn't
    /// finished stays queued.
    func cancelForegroundPass() { pass?.cancel() }

    private func foregroundPass() async {
        retryOpeningStore()
        store.adoptExtensionChanges(in: context)
        store.refreshTimeDependentState(in: context)
        updateSurfaces()
        // On temporary storage, found screenshots and synced rows would be
        // lost when the app closes, and the scan cursor would skip them.
        guard storeProblem == nil else { return }

        await scanAndProcess(allowsNetwork: true)
        await syncNow()
        await PhotoCleanupService.run(in: context)
        updateSurfaces()
    }

    /// Finds new screenshots (Pro) and works through the queue. Free users have
    /// no automatic scan, but shared items and backfills still need the queue.
    ///
    /// Returns how many commitments were added.
    @discardableResult
    private func scanAndProcess(allowsNetwork: Bool) async -> Int {
        guard storeProblem == nil else { return 0 }
        if subscription.currentTier >= .pro, PhotoLibraryService.access().canRead {
            do {
                try await processing.scan(in: context)
            } catch {
                AppLogger.processing.error("Scan stopped: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Another caller reports what it is still finding.
        guard !processing.isRunning else { return 0 }
        return await processQueue(allowsNetwork: allowsNetwork).commitmentsFound
    }

    /// Works through the queue, for example after the user tapped Retry.
    @discardableResult
    func processQueue(allowsNetwork: Bool = true) async -> ScreenshotProcessingService.Progress {
        guard !processing.isRunning, !isDeleting, storeProblem == nil else { return processing.progress }
        let result = await processing.drain(
            in: context, options: .current(tier: subscription.currentTier, allowsNetwork: allowsNetwork)
        )
        foundCount = result.commitmentsFound
        return result
    }

    func clearFoundCount() { foundCount = 0 }

    func syncNow(isManual: Bool = false) async {
        guard storeProblem == nil else { return }
        guard let userID = syncUserID else {
            if let deletionUserID { await sync.sendDeletions(userID: deletionUserID, in: context) }
            return
        }
        await sync.sync(userID: userID, in: context, isManual: isManual)
        guard !Task.isCancelled else { return }
        // The server answers 403 until it has seen the purchase.
        if sync.state == .failed(.subscriptionRequired), (try? await account.presentCurrentPurchase()) != nil {
            await sync.sync(userID: userID, in: context, isManual: isManual)
        }
    }

    /// Background App Refresh. Stays on the device.
    func runBackgroundPass() async {
        guard !isDeleting else { return }
        retryOpeningStore()
        guard storeProblem == nil else { return }
        await subscription.refresh()
        store.adoptExtensionChanges(in: context)
        store.refreshTimeDependentState(in: context)
        let waiting = reviewCount()
        let added = await scanAndProcess(allowsNetwork: false)
        DigestNotificationService.announceFindings(added: added, toReview: max(0, reviewCount() - waiting))
        updateSurfaces()
    }

    /// iOS gives a silent push about 30 seconds before it suspends the app.
    static let pushBudget: Duration = .seconds(25)

    /// Silent push: another device changed something. Stops when the budget
    /// runs out; what didn't finish syncs on the next pass.
    func handleSyncPush(budget: Duration = pushBudget) async -> Bool {
        guard storeProblem == nil, !isDeleting else { return false }
        let work = Task {
            await self.account.load()
            guard !Task.isCancelled else { return }
            await self.syncNow()
        }
        let timer = Task {
            try? await Task.sleep(for: budget)
            guard !Task.isCancelled else { return }
            AppLogger.sync.error("Push sync stopped: out of time")
            work.cancel()
            self.sync.cancelRunning()
        }
        await work.value
        timer.cancel()
        guard !work.isCancelled else { return false }
        if case .synced = sync.state { return true }
        return false
    }

    // MARK: - Reactions

    private func updateSyncActivation() {
        AppGroupDefaults.isSyncActive = syncUserID != nil
        guard syncUserID != nil else {
            // Only Pro+ users who signed in receive pushes.
            if UIApplication.shared.isRegisteredForRemoteNotifications {
                UIApplication.shared.unregisterForRemoteNotifications()
            }
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
        sync.updatePendingCount(in: context)
    }

    private func didSave(_ context: ModelContext, _ change: CommitmentStore.Change) {
        if let message = calendarReconciler.reconcile(in: context, reportsErrors: change == .local) {
            store.saveErrorMessage = message
        }
        updateSurfaces()
        guard storeProblem == nil else { return }
        guard let userID = syncUserID else {
            if change == .local, let deletionUserID {
                Task { await sync.sendDeletions(userID: deletionUserID, in: context) }
            }
            return
        }
        sync.updatePendingCount(in: context)
        if change == .local { sync.schedule(userID: userID, in: context) }
    }

    /// Watch, Live Activity, badge and digest. Widgets and reminders are
    /// updated by the store, because extensions need those too.
    private func updateSurfaces() {
        let open = CommitmentStore.openCommitments(in: context)
        let visible = open.filter { !$0.isSnoozed }
        // It shows a name and a promise on the Lock Screen.
        LiveActivityService.reconcile(AppGroupDefaults.isAppLockOn ? [] : visible.compactMap { commitment in
            commitment.deadline.map {
                LiveActivityService.Candidate(
                    id: commitment.id, entityName: commitment.entityName, summary: commitment.summary,
                    deadline: $0, dueBy: DeadlineRules.overdueInstant(for: $0)
                )
            }
        })
        let overdue = open.filter(\.isOverdue).count
        DigestNotificationService.update(.init(
            openCount: open.count,
            overdueCount: overdue,
            dueThisWeek: visible.filter { commitment in
                guard !commitment.isOverdue, let deadline = commitment.deadline else { return false }
                return DeadlineRules.daysUntil(deadline) <= 7
            }.count,
            toReview: reviewCount()
        ))
        watch?.send()
        Task { await DigestNotificationService.updateBadge(overdue: overdue) }
    }

    private func reviewCount() -> Int {
        let awaiting = ProcessingQueue.ProcessingStatus.awaitingReview.rawValue
        let texts = try? context.fetchCount(
            FetchDescriptor<ProcessingQueue>(predicate: #Predicate { $0.processingStatusRaw == awaiting })
        )
        let unclear = try? context.fetchCount(
            FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.needsAIProcessing })
        )
        return (texts ?? 0) + (unclear ?? 0)
    }

    // MARK: - Watch

    private func watchSnapshot() -> WatchSnapshot {
        WatchSnapshot(all: CommitmentStore.openCommitments(in: context).map {
            WatchSnapshot.Item(
                id: $0.id, entityName: $0.entityName, summary: $0.summary,
                deadline: $0.deadline, dollarAmount: $0.dollarAmount, status: $0.status
            )
        })
    }

    private func perform(_ command: WatchCommand) {
        guard command.action == .fulfill, let id = command.commitmentID else { return }
        let descriptor = FetchDescriptor<LocalCommitment>(predicate: #Predicate { $0.id == id })
        guard let commitment = try? context.fetch(descriptor).first, commitment.isOpen else { return }
        store.finish([commitment], as: .fulfilled)
    }

    // MARK: - Reminders

    /// Asks for permission the first time a reminder would be useful.
    func prepareReminders() async {
        guard !LaunchArguments.isUITesting else { return }
        await ReminderScheduler.requestPermissionIfNeeded()
        remindersSettingDidChange()
    }

    func remindersSettingDidChange() {
        store.reconcileReminders(in: context)
        updateSurfaces()
    }

    /// Notifications, widgets and the Live Activity leave out names and
    /// promises for people who lock the app.
    func appLockSettingDidChange() { store.publish(context, change: .derived) }

    /// The identifier ends with the commitment's id.
    func openReminder(_ identifier: String) {
        guard let id = UUID(uuidString: String(identifier.suffix(36))),
              let url = DeepLink.url(forCommitment: id) else { return }
        links.open(url, in: context)
    }

    // MARK: - Dispute summary

    /// Writes a timeline with the AI. Throws `BackendError`; the caller offers
    /// the local version then.
    func disputeSummary(for entity: LocalEntity) async throws -> String {
        let recent = entity.commitments.sorted { $0.createdAt < $1.createdAt }.suffix(DisputeSummaryRequest.maxItems)
        guard !recent.isEmpty else { throw BackendError(.invalidRequest) }
        let request = DisputeSummaryRequest(entityName: String(entity.name.prefix(200)), commitments: recent.map {
            .init(
                summary: $0.summary, madeOn: $0.screenshotDate ?? $0.createdAt, deadline: $0.deadline,
                dollarAmount: $0.dollarAmount, status: $0.status, source: $0.source
            )
        })
        let summary = try await account.withEntitlement { try await $0.disputeSummary(request) }
        PrivacyAuditService.recordDisputeSummary(
            commitmentCount: recent.count,
            textLength: request.commitments.reduce(request.entityName.count) { $0 + $1.summary.count },
            destination: AppConfiguration.backend?.functionsURL.host ?? "Seddly",
            in: context
        )
        try context.save()
        return summary
    }

    // MARK: - Deleting everything

    /// Deletes the server account, if there is one, then all local data. If the
    /// server can't confirm, nothing is deleted here and the error is thrown.
    /// Returns a note for the user, or nil.
    func deleteEverything() async throws -> String? {
        // It would empty the temporary store, delete the account and move the
        // scan cursor, while the real ledger stays on the device.
        if let storeProblem { throw storeProblem }
        isDeleting = true
        defer {
            isDeleting = false
            sync.resume()
        }
        cancelForegroundPass()
        await sync.pause()
        await pass?.value

        try await account.reload()
        let note = account.identity == nil ? nil : try await account.deleteAccount()

        // One by one, because a batch delete ignores the relationship between
        // commitments and people.
        for item in try context.fetch(FetchDescriptor<LocalCommitment>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<LocalEntity>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<ProcessingQueue>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<PrivacyAuditEntry>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<CustomWorkflow>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<SyncTombstone>()) { context.delete(item) }
        try store.save(context, change: .derived)
        sync.reset()

        removeExports()

        // Otherwise the next scan would bring the same screenshots back.
        AppGroupDefaults.scanCursor = .now
        AppGroupDefaults.store.removeObject(forKey: AppGroupDefaults.Key.autoAnalyze)
        AppGroupDefaults.store.removeObject(forKey: AppGroupDefaults.Key.liveActivity)
        return note
    }

    /// Shared files stay in the temporary folder until iOS empties it.
    private func removeExports() {
        let files = FileManager.default
        let exports = try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)
        for file in exports ?? [] where ["csv", "json", "pdf"].contains(file.pathExtension) {
            do {
                try files.removeItem(at: file)
            } catch {
                AppLogger.general.error("Export not removed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
