import Foundation
import Observation
import SwiftData
import UIKit

/// Turns screenshots and shared text into commitments.
///
/// Every screenshot first gets a queue row; the row records how far it got.
/// Work can therefore stop anywhere (offline, app closed, server down) and
/// continue later without losing or repeating anything.
@MainActor
@Observable
final class ScreenshotProcessingService {
    struct Options: Equatable, Sendable {
        var tier: SubscriptionTier
        /// Send text to the AI without asking for each item.
        var autoAnalyze: Bool
        /// The user's Offline Mode switch: nothing is ever sent.
        var staysOnDevice: Bool
        /// False in the background, where AI items wait for the next launch.
        var allowsNetwork = true

        var usesAI: Bool { tier >= .pro && !staysOnDevice }

        static func current(tier: SubscriptionTier, allowsNetwork: Bool = true) -> Options {
            Options(
                tier: tier,
                autoAnalyze: AppGroupDefaults.isAutoAnalyzeOn,
                staysOnDevice: AppGroupDefaults.isOfflineModeOn,
                allowsNetwork: allowsNetwork
            )
        }
    }

    struct Progress: Equatable, Sendable {
        var total = 0
        var done = 0
        var commitmentsFound = 0
        /// Items that stopped with a reason; they stay in the queue.
        var failed = 0
    }

    private(set) var isRunning = false
    private(set) var progress = Progress()
    /// True while the app runs on temporary storage. Nothing is scanned or
    /// processed then: the rows would be lost and the scan cursor would move
    /// past the screenshots for good.
    @ObservationIgnored var isSuspended = false

    /// Reads one item's text and returns what the server found. The date is
    /// when the screenshot was taken, so "tomorrow" means the day after it.
    typealias Extractor = @MainActor (_ text: String, _ capturedAt: Date) async throws -> [ExtractedCommitment]
    /// Reads the text of a screenshot.
    typealias Reader = @Sendable (_ assetID: String, _ allowsDownload: Bool) async throws -> String

    @ObservationIgnored private let store: CommitmentStore
    @ObservationIgnored private let destination: String
    @ObservationIgnored private let extract: Extractor
    @ObservationIgnored private let read: Reader

    init(
        store: CommitmentStore,
        destination: String,
        extract: @escaping Extractor,
        read: @escaping Reader = { id, allowsDownload in
            try await TextRecognizer.text(in: PhotoLibraryService.image(for: id, allowsDownload: allowsDownload))
        }
    ) {
        self.store = store
        self.destination = destination
        self.extract = extract
        self.read = read
    }

    // MARK: - Finding screenshots

    /// Queues screenshots taken since the last scan. The first scan starts with
    /// today's; older ones are only read when the user asks for a backfill.
    func scan(in context: ModelContext, now: Date = .now) async throws {
        guard !isSuspended else { return }
        let cursor = AppGroupDefaults.scanCursor ?? Calendar.current.startOfDay(for: now)
        let items = await PhotoLibraryService.screenshots(since: cursor)
        let recorded = try await enqueue(items, in: context).recorded
        AppGroupDefaults.scanCursor = ScanCursor.advance(from: cursor, items: items, recorded: recorded)
    }

    /// Queues everything since `date`. Returns how many screenshots are new.
    func enqueueBackfill(since date: Date?, in context: ModelContext) async throws -> Int {
        guard !isSuspended else { return 0 }
        let items = await PhotoLibraryService.screenshots(since: date)
        return try await enqueue(items, in: context).added
    }

    /// Adds rows for items not seen before. Works in batches: an interruption
    /// keeps the finished part, and the screen stays responsive with thousands
    /// of screenshots. Each batch looks again at what is queued, because a scan
    /// and a backfill may take turns.
    private func enqueue(
        _ items: [ScanCursor.Item], in context: ModelContext
    ) async throws -> (recorded: Set<String>, added: Int) {
        var recorded: Set<String> = []
        var added = 0
        for batch in ScanCursor.batches(items) {
            let ids = batch.map(\.id)
            var descriptor = FetchDescriptor<ProcessingQueue>(predicate: #Predicate { ids.contains($0.screenshotAssetID) })
            descriptor.propertiesToFetch = [\.screenshotAssetID]
            let queued = Set(try context.fetch(descriptor).map(\.screenshotAssetID))
            let missing = batch.filter { !queued.contains($0.id) }
            for item in missing {
                context.insert(ProcessingQueue(screenshotAssetID: item.id, screenshotDate: item.createdAt))
            }
            if !missing.isEmpty { try context.save() }
            recorded.formUnion(ids)
            added += missing.count
            await Task.yield()
        }
        return (recorded, added)
    }

    // MARK: - Working through the queue

    /// Processes every row that is due, newest first so recent promises appear
    /// first. Returns when done, cancelled, or already running elsewhere.
    ///
    /// - Parameter options: read again for every item, so that switching off
    ///   the AI also stops what is still waiting in this run.
    @discardableResult
    func drain(
        in context: ModelContext, options: @autoclosure () -> Options, now: Date = .now
    ) async -> Progress {
        guard !isRunning, !isSuspended else { return progress }
        isRunning = true
        defer { isRunning = false }

        progress = Progress()
        // Rows can become due while this runs, for example when the user
        // approves one. The limit stops a row that never settles.
        var attempts: [UUID: Int] = [:]
        while !Task.isCancelled {
            let due = Self.due(in: context, options: options(), now: now).filter { attempts[$0, default: 0] < 3 }
            guard !due.isEmpty else { break }
            progress.total += due.count
            for id in due {
                if Task.isCancelled { break }
                attempts[id, default: 0] += 1
                // Look it up again: it may have been deleted while waiting.
                guard let row = Self.row(id, in: context), row.processingStatus == .pending else {
                    progress.done += 1
                    continue
                }
                let current = options()
                progress.commitmentsFound += await process(row, in: context, options: current)
                progress.done += 1
                guard let failure = Self.row(id, in: context)?.failure else { continue }
                progress.failed += 1
                // Every other item would fail the same way.
                if current.allowsNetwork, Self.stopsRun.contains(failure) {
                    return progress
                }
            }
        }
        return progress
    }

    private static let stopsRun: Set<ServiceFailure> = [
        .offline, .signedOut, .subscriptionRequired, .rateLimited, .serviceUnavailable, .notConfigured,
    ]

    /// Rows to work on, newest screenshot first.
    private static func due(in context: ModelContext, options: Options, now: Date) -> [UUID] {
        let pending = ProcessingQueue.ProcessingStatus.pending.rawValue
        let descriptor = FetchDescriptor<ProcessingQueue>(predicate: #Predicate { $0.processingStatusRaw == pending })
        return ((try? context.fetch(descriptor)) ?? [])
            .filter { isDue($0, options: options, now: now) }
            .sorted { ($0.screenshotDate ?? $0.createdAt) > ($1.screenshotDate ?? $1.createdAt) }
            .map(\.id)
    }

    private static func row(_ id: UUID, in context: ModelContext) -> ProcessingQueue? {
        try? context.fetch(FetchDescriptor<ProcessingQueue>(predicate: #Predicate { $0.id == id })).first
    }

    /// False once the row was deleted, for example by Delete All Data while a
    /// request was running. Its other properties must not be read then.
    private static func exists(_ row: ProcessingQueue) -> Bool { row.modelContext != nil && !row.isDeleted }

    private static func isDue(_ row: ProcessingQueue, options: Options, now: Date) -> Bool {
        if row.failure != nil {
            guard let next = row.nextAttemptAt, next <= now else { return false }
        }
        // Text is known, so all that is left is the AI call.
        let waitsForAI = row.extractedText != nil && options.usesAI && !options.allowsNetwork
        return !waitsForAI
    }

    /// Takes one row as far as it can go. Returns the number of commitments added.
    private func process(_ row: ProcessingQueue, in context: ModelContext, options: Options) async -> Int {
        do {
            let text = try await recognizedText(of: row, options: options)
            guard isWorthAnalysing(row, text: text) else {
                row.finish(.skipped)
                try context.save()
                return 0
            }
            guard options.usesAI, text.utf16.count <= BackendClient.maxTextLength else {
                return try analyseOnDevice(row, text: text, in: context)
            }
            guard row.isApprovedForAI || options.autoAnalyze else {
                row.finish(.awaitingReview)
                try context.save()
                return 0
            }
            guard options.allowsNetwork else {
                try context.save()
                return 0
            }
            return try await analyseWithAI(row, text: text, options: options, in: context)
        } catch {
            fail(row, error, in: context)
            return 0
        }
    }

    private func fail(_ row: ProcessingQueue, _ error: any Error, in context: ModelContext) {
        guard Self.exists(row) else { return }
        let failure = BackendError(wrapping: error)
        // Closing the app is not a problem the user has to know about.
        guard failure.failure != .cancelled else { return }
        row.recordFailure(failure.failure, retryAfter: failure.retryAfter)
        AppLogger.processing.error("Item stays queued: \(failure.failure.rawValue, privacy: .public)")
        do {
            try context.save()
        } catch {
            AppLogger.processing.error("Queue not saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func recognizedText(of row: ProcessingQueue, options: Options) async throws -> String {
        if let text = row.extractedText { return text }
        let text = try await read(row.screenshotAssetID, options.allowsNetwork)
        guard Self.exists(row) else { throw CancellationError() }
        row.extractedText = text
        return text
    }

    private func isWorthAnalysing(_ row: ProcessingQueue, text: String) -> Bool {
        let category = ClassifierService.classify(text: text)
        let score = RuleFilterService.score(text: text)
        row.classifierResult = category.rawValue
        row.ruleBasedScore = score
        // Text the user shared or approved is analysed whatever the rules say.
        if row.source != .auto || row.isApprovedForAI { return !text.isEmpty }
        return score >= ClassifierFeedbackService.currentThreshold()
    }

    // MARK: - Results

    private func analyseOnDevice(_ row: ProcessingQueue, text: String, in context: ModelContext) throws -> Int {
        guard let draft = Self.onDeviceDraft(
            text: text, capturedAt: row.screenshotDate ?? row.createdAt, source: row.source, assetID: row.screenshotAssetID
        ) else {
            row.finish(.completed)
            try context.save()
            return 0
        }
        // One save for both, so a crash can't leave a commitment whose row
        // would create it again.
        row.finish(.completed)
        try store.add(draft, in: context)
        return 1
    }

    static func onDeviceDraft(
        text: String, capturedAt: Date, source: CommitmentSource, assetID: String?
    ) -> CommitmentDraft? {
        guard let parsed = OnDeviceParser.parse(text, capturedAt: capturedAt) else { return nil }
        return CommitmentDraft(parsed, text: text, capturedAt: capturedAt, source: source, assetID: assetID)
    }

    private func analyseWithAI(
        _ row: ProcessingQueue, text: String, options: Options, in context: ModelContext
    ) async throws -> Int {
        let found: [ExtractedCommitment]
        do {
            found = try await extract(text, row.screenshotDate ?? row.createdAt)
        } catch {
            // An answer, even an error, means that the text left the device.
            if BackendError(wrapping: error).status != nil, Self.exists(row) {
                PrivacyAuditService.recordAIExtraction(textLength: text.count, destination: destination, in: context)
            }
            throw error
        }
        // Everything was deleted meanwhile, and the log with it.
        guard Self.exists(row) else { return 0 }
        PrivacyAuditService.recordAIExtraction(textLength: text.count, destination: destination, in: context)

        let captured = row.screenshotDate ?? row.createdAt
        // Read on the device too: the phone number is never asked of the AI.
        let phone = OnDeviceParser.parse(text, capturedAt: captured)?.phone
        let drafts = found.filter { $0.clampedConfidence >= 4 }.map { item in
            CommitmentDraft(
                entityName: item.counterparty ?? OnDeviceParser.unknownCounterparty,
                summary: String(item.text.prefix(500)),
                fullText: text,
                deadline: item.deadline.flatMap { WireDate.day($0) },
                dollarAmount: item.amount,
                confidence: item.clampedConfidence,
                reasoning: item.reasoning,
                source: row.source,
                type: item.commitmentType,
                category: item.commitmentCategory ?? .uncategorized,
                screenshotAssetID: row.screenshotAssetID,
                screenshotDate: captured,
                phone: phone,
                needsReview: item.clampedConfidence < 7 && !options.autoAnalyze
            )
        }
        row.finish(.completed)
        if drafts.isEmpty { try context.save() } else { try store.add(drafts, in: context) }
        return drafts.count
    }

    // MARK: - Decisions made by the user

    /// The user checked the text and agreed to send it.
    func approve(_ row: ProcessingQueue, text: String, in context: ModelContext) throws {
        row.extractedText = text
        row.isApprovedForAI = true
        row.requestRetry()
        try context.save()
    }

    /// The user doesn't want this text sent. It is still read on the device.
    @discardableResult
    func keepOnDevice(_ row: ProcessingQueue, in context: ModelContext) throws -> Int {
        guard let text = row.extractedText else {
            row.finish(.skipped)
            try context.save()
            return 0
        }
        return try analyseOnDevice(row, text: text, in: context)
    }

    func retry(_ rows: [ProcessingQueue], in context: ModelContext) throws {
        for row in rows { row.requestRetry() }
        try context.save()
    }

    /// Gives up on an item but remembers it, so a scan won't queue it again.
    func discard(_ row: ProcessingQueue, in context: ModelContext) throws {
        row.finish(.skipped)
        try context.save()
    }
}
