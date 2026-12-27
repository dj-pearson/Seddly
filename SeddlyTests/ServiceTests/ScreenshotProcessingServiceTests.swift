import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("Screenshot processing")
struct ScreenshotProcessingServiceTests {
    /// Plays the AI service and counts what it was sent.
    @MainActor
    private final class FakeAI {
        var sent: [String] = []
        var dates: [Date] = []
        var failure: BackendError?
        var answer: [ExtractedCommitment] = []

        func extract(_ text: String, capturedAt: Date = .now) throws -> [ExtractedCommitment] {
            sent.append(text)
            dates.append(capturedAt)
            if let failure { throw failure }
            return answer
        }
    }

    private nonisolated static let promise = "Dave the Plumber\nI will fix the sink by Friday for $150"

    private let context: ModelContext
    private let fakeAI = FakeAI()
    private let service: ScreenshotProcessingService

    init() throws {
        context = try TestStore.context()
        let fake = fakeAI
        service = ScreenshotProcessingService(
            store: CommitmentStore { nil }, destination: "api.example.com",
            extract: { text, capturedAt in try fake.extract(text, capturedAt: capturedAt) },
            read: { id, _ in
                if id == "deleted" { throw BackendError(.photoUnavailable) }
                return id == "menu" ? "Settings Menu Options" : Self.promise
            }
        )
    }

    private let free = ScreenshotProcessingService.Options(tier: .free, autoAnalyze: true, staysOnDevice: false)
    private let pro = ScreenshotProcessingService.Options(tier: .pro, autoAnalyze: false, staysOnDevice: false)
    private let proAuto = ScreenshotProcessingService.Options(tier: .pro, autoAnalyze: true, staysOnDevice: false)

    private func queue(_ assetID: String) throws -> ProcessingQueue {
        let row = ProcessingQueue(screenshotAssetID: assetID, screenshotDate: .now)
        context.insert(row)
        try context.save()
        return row
    }

    private func commitments() throws -> [LocalCommitment] { try context.fetch(FetchDescriptor<LocalCommitment>()) }
    private func auditCount() throws -> Int { try context.fetchCount(FetchDescriptor<PrivacyAuditEntry>()) }

    @Test("Free: read on the device, nothing is sent and the log stays empty")
    func freeTier() async throws {
        let row = try queue("chat")
        let progress = await service.drain(in: context, options: free)

        #expect(progress.commitmentsFound == 1)
        #expect(row.processingStatus == .completed)
        let found = try #require(try commitments().first)
        #expect(found.dollarAmount == 150)
        #expect(found.deadline != nil)
        #expect(found.source == .auto)
        #expect(fakeAI.sent.isEmpty)
        #expect(try auditCount() == 0)
    }

    @Test("Screens without a promise are skipped")
    func irrelevant() async throws {
        let row = try queue("menu")
        await service.drain(in: context, options: free)
        #expect(row.processingStatus == .skipped)
        #expect(try commitments().isEmpty)
    }

    @Test("Pro: text waits for the user's approval, then is sent")
    func approval() async throws {
        fakeAI.answer = [ExtractedCommitment(text: "Fix the sink", type: "promise", confidence: 9)]
        let row = try queue("chat")
        await service.drain(in: context, options: pro)
        #expect(row.processingStatus == .awaitingReview)
        #expect(fakeAI.sent.isEmpty)

        try service.approve(row, text: "I will fix the sink", in: context)
        await service.drain(in: context, options: pro)
        #expect(fakeAI.sent == ["I will fix the sink"])
        #expect(row.processingStatus == .completed)
        #expect(try commitments().map(\.summary) == ["Fix the sink"])
        #expect(try auditCount() == 1)
    }

    @Test("Pro: declining keeps the text on the device")
    func keepOnDevice() async throws {
        let row = try queue("chat")
        await service.drain(in: context, options: pro)
        #expect(try service.keepOnDevice(row, in: context) == 1)
        #expect(row.processingStatus == .completed)
        #expect(fakeAI.sent.isEmpty)
    }

    @Test("Offline Mode overrides a subscription")
    func offlineMode() async throws {
        _ = try queue("chat")
        var options = proAuto
        options.staysOnDevice = true
        await service.drain(in: context, options: options)
        #expect(fakeAI.sent.isEmpty)
        #expect(try commitments().count == 1)
    }

    @Test("Switching to on-device detection stops what is still waiting")
    func switchedOffMeanwhile() async throws {
        _ = try queue("first")
        _ = try queue("second")
        // On until the first text was sent.
        await service.drain(in: context, options: fakeAI.sent.isEmpty ? proAuto : free)
        #expect(fakeAI.sent.count == 1)
        #expect(try commitments().count == 1)
    }

    @Test("A failed request stays queued with its reason until it is retried")
    func failureAndRetry() async throws {
        fakeAI.failure = BackendError(.subscriptionRequired, status: 402)
        let row = try queue("chat")
        let progress = await service.drain(in: context, options: proAuto)
        #expect(progress.failed == 1)
        #expect(row.needsAttention)
        #expect(row.failure == .subscriptionRequired)

        // Nothing happens until the user asks.
        await service.drain(in: context, options: proAuto)
        #expect(fakeAI.sent.count == 1)

        fakeAI.failure = nil
        fakeAI.answer = [ExtractedCommitment(text: "Fix the sink", type: "promise", confidence: 9)]
        try service.retry([row], in: context)
        await service.drain(in: context, options: proAuto)
        #expect(row.processingStatus == .completed)
        #expect(row.failure == nil)
        #expect(try commitments().count == 1)
    }

    @Test("A missing screenshot does not stop the others")
    func missingScreenshot() async throws {
        let missing = try queue("deleted")
        _ = try queue("chat")
        await service.drain(in: context, options: free)
        #expect(missing.failure == .photoUnavailable)
        #expect(try commitments().count == 1)
    }

    @Test("In the background, AI items keep their text and wait")
    func background() async throws {
        let row = try queue("chat")
        var options = proAuto
        options.allowsNetwork = false
        await service.drain(in: context, options: options)
        #expect(row.processingStatus == .pending)
        #expect(row.extractedText != nil)
        #expect(fakeAI.sent.isEmpty)
    }

    @Test("On temporary storage nothing is processed and the scan cursor stays")
    func suspended() async throws {
        let saved = AppGroupDefaults.scanCursor
        defer { AppGroupDefaults.scanCursor = saved }
        let cursor = Date(timeIntervalSince1970: 1_700_000_000)
        AppGroupDefaults.scanCursor = cursor

        let row = try queue("chat")
        service.isSuspended = true
        try await service.scan(in: context)
        #expect(AppGroupDefaults.scanCursor == cursor)
        #expect(try await service.enqueueBackfill(since: nil, in: context) == 0)
        let progress = await service.drain(in: context, options: free)
        #expect(progress.total == 0)
        #expect(row.processingStatus == .pending)

        service.isSuspended = false
        await service.drain(in: context, options: free)
        #expect(row.processingStatus == .completed)
    }

    @Test("The AI is told when the screenshot was taken")
    func referenceDate() async throws {
        let taken = Date(timeIntervalSince1970: 1_750_000_000)
        let row = ProcessingQueue(screenshotAssetID: "chat", screenshotDate: taken)
        context.insert(row)
        try context.save()
        await service.drain(in: context, options: proAuto)
        #expect(fakeAI.dates == [taken])
    }

    @Test("Unreadable model output is final for that item and doesn't stop the rest")
    func modelOutputInvalid() async throws {
        fakeAI.failure = BackendError(.modelOutputInvalid, status: 422)
        let first = try queue("first")
        let second = try queue("second")
        let progress = await service.drain(in: context, options: proAuto)
        #expect(fakeAI.sent.count == 2)
        #expect(progress.failed == 2)
        for row in [first, second] {
            #expect(row.failure == .modelOutputInvalid)
            #expect(row.nextAttemptAt == nil)
        }
        await service.drain(in: context, options: proAuto)
        #expect(fakeAI.sent.count == 2)
    }

    @Test("A discarded item is remembered")
    func discard() throws {
        let row = try queue("chat")
        try service.discard(row, in: context)
        #expect(row.processingStatus == .skipped)
        #expect(try context.fetchCount(FetchDescriptor<ProcessingQueue>()) == 1)
    }
}
