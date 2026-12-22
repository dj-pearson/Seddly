import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class ManualEntryViewModel {
    var entityName = ""
    var summary = ""
    var deadline: Date?
    var hasDeadline = false
    var dollarAmount = ""
    var notes = ""
    var category: CommitmentCategory = .uncategorized

    /// Identifier of an attached screenshot in the photo library.
    var screenshotAssetID: String?

    static let entityNameMaxLength = 100
    static let summaryMaxLength = 500

    var entityNameError: String? {
        let trimmed = entityName.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Entity name is required" }
        if trimmed.count > Self.entityNameMaxLength { return "Entity name must be \(Self.entityNameMaxLength) characters or fewer" }
        return nil
    }

    var summaryError: String? {
        let trimmed = summary.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Summary is required" }
        if trimmed.count > Self.summaryMaxLength { return "Summary must be \(Self.summaryMaxLength) characters or fewer" }
        return nil
    }

    var dollarAmountError: String? {
        guard !dollarAmount.isEmpty else { return nil }
        let cleaned = dollarAmount.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        // Reject empty after cleanup (e.g. "$" or "$$")
        guard !cleaned.isEmpty else { return "Enter a valid dollar amount" }
        // Reject multiple decimal points (e.g. "1.2.3")
        if cleaned.filter({ $0 == "." }).count > 1 { return "Invalid format — too many decimal points" }
        // Reject non-numeric characters after cleanup
        let validChars = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "."))
        if cleaned.unicodeScalars.contains(where: { !validChars.contains($0) }) {
            return "Amount contains invalid characters"
        }
        guard let value = Decimal(string: cleaned) else { return "Enter a valid dollar amount" }
        if value < 0 { return "Amount must be a positive number" }
        return nil
    }

    var isValid: Bool {
        entityNameError == nil && summaryError == nil && dollarAmountError == nil
    }

    /// The day shown in the picker until another one is chosen.
    var shownDeadline: Date {
        get { deadline ?? .now }
        set { deadline = newValue }
    }

    @discardableResult
    func createCommitment(in context: ModelContext, store: CommitmentStore = .shared) throws -> LocalCommitment {
        let cleaned = dollarAmount.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        let promise = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let commitment = try store.add(
            CommitmentDraft(
                entityName: entityName,
                summary: promise,
                fullText: promise,
                deadline: hasDeadline ? shownDeadline : nil,
                dollarAmount: Decimal(string: cleaned),
                source: .manual,
                category: category,
                screenshotAssetID: screenshotAssetID,
                notes: notes.isEmpty ? nil : notes
            ),
            in: context
        )
        ClassifierFeedbackService.recordManualAddition()
        return commitment
    }

    func reset() {
        entityName = ""
        summary = ""
        deadline = nil
        hasDeadline = false
        dollarAmount = ""
        notes = ""
        category = .uncategorized
        screenshotAssetID = nil
    }
}
