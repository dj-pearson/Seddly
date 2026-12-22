import Foundation
import SwiftData
import Testing
@testable import Seddly

@MainActor
@Suite("Privacy log")
struct PrivacyAuditServiceTests {
    private let context: ModelContext

    init() throws { context = try TestStore.context() }

    @Test("Each kind of upload is logged with its size and destination")
    func entries() throws {
        PrivacyAuditService.recordAIExtraction(textLength: 1500, destination: "api.example.com", in: context)
        PrivacyAuditService.recordDisputeSummary(
            commitmentCount: 3, textLength: 800, destination: "api.example.com", in: context
        )
        try context.save()

        let report = try PrivacyAuditService.generateReport(context: context)
        #expect(report.totalEvents == 2)
        #expect(report.totalCharactersSent == 2300)
        #expect(report.countsByType == [.aiExtraction: 1, .disputeSummary: 1])
        #expect(report.entries.allSatisfy { $0.destination == "api.example.com" })
        #expect(report.entries.contains { $0.dataSummary.contains("3 commitments") })
    }

    @Test("The export has every section")
    func export() throws {
        PrivacyAuditService.recordAIExtraction(textLength: 500, destination: "api.example.com", in: context)
        try context.save()
        let output = try PrivacyAuditService.exportReport(context: context)
        #expect(output.contains("Total data transmissions: 1"))
        #expect(output.contains("Total characters sent off-device: 500"))
        #expect(output.contains("BREAKDOWN BY TYPE"))
        #expect(output.contains("DETAILED LOG"))
    }
}
