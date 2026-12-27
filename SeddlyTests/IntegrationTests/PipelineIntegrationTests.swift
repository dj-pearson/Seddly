import SwiftData
import Testing
import UIKit
@testable import Seddly

/// From pixels to the ledger, with the real text recognition.
@MainActor
@Suite("Screenshot to ledger")
struct PipelineIntegrationTests {
    @Test("A free user's screenshot becomes a commitment without any request")
    func screenshotToCommitment() async throws {
        let context = try TestStore.context()
        let service = ScreenshotProcessingService(
            store: CommitmentStore { nil },
            destination: "api.example.com",
            extract: { _, _ in
                Issue.record("The free plan must not send text")
                return []
            },
            read: { _, _ in try await TextRecognizer.text(in: TextRecognizerTests.image("I will pay you $5,000 by Friday")) }
        )
        context.insert(ProcessingQueue(screenshotAssetID: "asset", screenshotDate: .now))
        try context.save()

        await service.drain(in: context, options: .init(tier: .free, autoAnalyze: false, staysOnDevice: false))

        let commitment = try #require(try context.fetch(FetchDescriptor<LocalCommitment>()).first)
        #expect(commitment.dollarAmount == 5000)
        #expect(commitment.deadline != nil)
        #expect(commitment.screenshotAssetID == "asset")
        #expect(try context.fetchCount(FetchDescriptor<PrivacyAuditEntry>()) == 0)
    }
}
