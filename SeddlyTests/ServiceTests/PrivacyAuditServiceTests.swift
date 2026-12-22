import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("Privacy log")
struct PrivacyAuditServiceTests {
    private let context: ModelContext

    init() throws { context = try TestStore.context() }

    @Test("The log lists each upload with its size and destination")
    func report() throws {
        PrivacyAuditService.recordAIExtraction(textLength: 1_500, destination: "api.example.com", in: context)
        PrivacyAuditService.recordDisputeSummary(
            commitmentCount: 3, textLength: 800, destination: "api.example.com", in: context
        )
        try context.save()

        let entries = try context.fetch(FetchDescriptor<PrivacyAuditEntry>())
        #expect(Set(entries.map(\.eventType)) == [.aiExtraction, .disputeSummary])
        #expect(entries.allSatisfy { $0.destination == "api.example.com" })

        let report = PrivacyAuditService.report(on: entries)
        #expect(report.contains("3 commitments"))
        #expect(report.contains("api.example.com"))
        #expect(report.contains(2_300.formatted()))
    }
}
