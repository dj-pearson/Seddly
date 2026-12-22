import Foundation
import Testing
@testable import Seddly

@Suite("DataExportService Tests")
struct DataExportServiceTests {
    @Test("CSV export includes header and data")
    func csvExport() {
        let commitment = LocalCommitment(
            entityName: "Test Landlord",
            summary: "Fix the AC",
            fullText: "I'll fix the AC by Friday"
        )

        let csv = DataExportService.exportCSV([commitment])
        #expect(csv.contains("ID,Entity,Summary"))
        #expect(csv.contains("Test Landlord"))
        #expect(csv.contains("Fix the AC"))
    }

    @Test("JSON export produces valid structure")
    func jsonExport() throws {
        let commitment = LocalCommitment(
            entityName: "Client Co",
            summary: "Pay invoice",
            fullText: "We'll pay Net 30"
        )

        let json = try DataExportService.exportJSON([commitment])
        #expect(json.contains("Client Co"))
        #expect(json.contains("Pay invoice"))
        #expect(json.starts(with: "["))
    }

    @Test("CSV escapes commas and quotes")
    func csvEscaping() {
        let commitment = LocalCommitment(
            entityName: "Smith, John",
            summary: "He said \"by Friday\"",
            fullText: "test"
        )

        let csv = DataExportService.exportCSV([commitment])
        #expect(csv.contains("\"Smith, John\""))
    }

    @Test("Empty array exports cleanly")
    func emptyExport() throws {
        let csv = DataExportService.exportCSV([])
        #expect(csv.contains("ID,Entity,Summary"))

        let json = try DataExportService.exportJSON([])
        #expect(json == "[\n\n]")
    }

    @Test("A spreadsheet does not run text as a formula")
    func csvFormula() {
        let commitment = LocalCommitment(entityName: "=HYPERLINK(\"x\")", summary: "Pay", fullText: "Pay")
        #expect(DataExportService.exportCSV([commitment]).contains("\"'=HYPERLINK("))
    }

    @Test("The file has a readable name and opens in Excel with the right letters")
    func file() throws {
        let commitment = LocalCommitment(entityName: "Müller", summary: "Pay", fullText: "Pay")
        let url = try DataExportService.write([commitment], as: .csv)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(url.lastPathComponent.hasPrefix("Seddly-"))
        #expect(url.pathExtension == "csv")
        #expect(try Data(contentsOf: url).starts(with: [0xEF, 0xBB, 0xBF]))
    }
}
