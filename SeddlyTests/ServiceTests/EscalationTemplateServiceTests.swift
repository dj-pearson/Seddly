import Foundation
import PDFKit
import Testing
@testable import Seddly

@Suite("Letters")
struct EscalationTemplateServiceTests {
    private let entity: LocalEntity = {
        let entity = LocalEntity(name: "Client Inc")
        entity.commitments = [
            LocalCommitment(
                entityName: "Client Inc", summary: "Pay the invoice", fullText: "t",
                deadline: TestStore.days(-5), dollarAmount: 5_000, status: .overdue
            ),
            LocalCommitment(entityName: "Client Inc", summary: "Replace the item", fullText: "t", status: .disputed),
            LocalCommitment(entityName: "Client Inc", summary: "Send the contract", fullText: "t", status: .fulfilled),
        ]
        return entity
    }()

    @Test("It lists what is open or disputed, with the recorded facts")
    func content() {
        let letter = EscalationTemplateService.generateLetter(for: entity, category: .freelance, senderName: "Jane Doe")
        #expect(letter.contains("To: Client Inc"))
        #expect(letter.contains("From: Jane Doe"))
        #expect(letter.contains("1. Pay the invoice"))
        #expect(letter.contains("2. Replace the item"))
        #expect(letter.contains("5,000"))
        #expect(letter.contains("(passed)"))
        #expect(!letter.contains("Send the contract"))
    }

    /// The app can't know which rights apply, so it must not claim any.
    @Test("No letter makes a legal claim or a threat", arguments: EscalationTemplateService.categories)
    func wording(_ category: CommitmentCategory) {
        let letter = EscalationTemplateService.generateLetter(for: entity, category: category, senderName: "Jane").lowercased()
        for word in [
            "breach", "legal action", "small claims", "withhold", "commissioner", "habitability", "collection agency",
            "bad faith", "violation", "attorney", "lawsuit", "rights",
        ] {
            #expect(!letter.contains(word), "\(word)")
        }
    }

    @Test("Every category with its own wording is offered")
    func categories() {
        #expect(Set(EscalationTemplateService.categories) == [.housing, .freelance, .purchases, .medical, .insurance])
    }
}

@MainActor
@Suite("Dispute PDF")
struct DisputePDFTests {
    @Test("The file name keeps letters and drops what a path can't hold", arguments: [
        ("Acme / Co. (West)", "Dispute-Summary-Acme-Co-West.pdf"), ("Müller", "Dispute-Summary-Müller.pdf"),
        ("../..", "Dispute-Summary-Seddly.pdf"),
    ])
    func fileName(_ name: String, _ expected: String) {
        #expect(DisputePDF.fileName(for: name) == expected)
    }

    @Test("Long summaries continue on new pages, also without paragraphs")
    func pages() throws {
        let text = Array(repeating: "They promised to fix the heater by Friday.", count: 400).joined(separator: " ")
        let data = DisputePDF.data(for: DisputeSummary(entityName: "Acme", text: text))
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount > 2)
        for index in 0 ..< document.pageCount {
            #expect(document.page(at: index)?.string?.contains("Not legal advice") == true)
        }
    }

    @Test("A summary that Claude wrote says so on every page")
    func aiLabel() throws {
        let text = Array(repeating: "They promised to fix the heater by Friday.", count: 400).joined(separator: " ")
        let data = DisputePDF.data(for: DisputeSummary(entityName: "Acme", text: text, isWrittenByAI: true))
        let document = try #require(PDFDocument(data: data))
        for index in 0 ..< document.pageCount {
            let page = document.page(at: index)?.string ?? ""
            #expect(page.contains("Written by AI (Anthropic Claude)"))
            #expect(!page.contains("factual timeline"))
        }
        let local = DisputeSummary(entityName: "Acme", text: "Fix the heater")
        #expect(!DisputePDF.footer(for: local).contains("AI"))
    }
}
