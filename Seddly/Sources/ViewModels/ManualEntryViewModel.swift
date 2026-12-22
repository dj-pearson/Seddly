import Foundation
import Observation
import SwiftData

/// The form for a new commitment, or for changing `original`.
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

    let original: LocalCommitment?
    private let locale: Locale
    /// The whole message, when the form was filled from copied text.
    private var pastedText: String?

    static let entityNameMaxLength = 100
    static let summaryMaxLength = 500

    init(editing original: LocalCommitment? = nil, locale: Locale = .current) {
        self.original = original
        self.locale = locale
        guard let original else { return }
        entityName = original.entityName
        summary = original.summary
        deadline = original.deadline
        hasDeadline = original.deadline != nil
        dollarAmount = original.dollarAmount.map(text) ?? ""
        notes = original.notes ?? ""
        category = original.category
        screenshotAssetID = original.screenshotAssetID
    }

    /// Without group separators, which are the harder part to type over.
    private func text(for amount: Decimal) -> String {
        amount.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(locale))
    }

    // MARK: - Checking

    var entityNameError: String? {
        let trimmed = entityName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return String(localized: "Enter who made the promise.") }
        if trimmed.count > Self.entityNameMaxLength {
            return String(localized: "Shorten the name to \(Self.entityNameMaxLength) characters.")
        }
        return nil
    }

    var summaryError: String? {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return String(localized: "Enter what was promised.") }
        if trimmed.count > Self.summaryMaxLength {
            return String(localized: "Shorten the promise to \(Self.summaryMaxLength) characters.")
        }
        return nil
    }

    private var typedAmount: String { dollarAmount.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var amount: Decimal? { MoneyParser.parse(typedAmount, locale: locale) }

    var dollarAmountError: String? {
        guard !typedAmount.isEmpty, amount == nil else { return nil }
        let example = Decimal(string: "1250.5")?.formatted(.number.precision(.fractionLength(2)).locale(locale)) ?? ""
        return String(localized: "Enter an amount such as \(example), or leave this empty.")
    }

    var isValid: Bool {
        entityNameError == nil && summaryError == nil && dollarAmountError == nil
    }

    /// The day shown in the picker until another one is chosen.
    var shownDeadline: Date {
        get { deadline ?? .now }
        set { deadline = newValue }
    }

    // MARK: - Filling in

    /// Reads a copied message on the device. What isn't recognised stays as it
    /// was, and without a recognised promise the text itself is used.
    func fill(from text: String, now: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        pastedText = text
        let parsed = OnDeviceParser.parse(text, capturedAt: now)
        summary = parsed?.summary ?? String(text.prefix(Self.summaryMaxLength))
        if let name = parsed?.counterparty { entityName = name }
        if let date = parsed?.deadline {
            deadline = date
            hasDeadline = true
        }
        if let amount = parsed?.dollarAmount { dollarAmount = self.text(for: amount) }
    }

    func use(_ template: CommitmentTemplate, now: Date = .now) {
        summary = template.defaultSummary
        category = template.category
        guard let days = template.suggestedDeadlineDays else { return }
        hasDeadline = true
        deadline = Calendar.current.date(byAdding: .day, value: days, to: now)
    }

    // MARK: - Saving

    @discardableResult
    func save(in context: ModelContext, store: CommitmentStore = .shared) throws -> LocalCommitment {
        let name = entityName.trimmingCharacters(in: .whitespacesAndNewlines)
        let promise = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let original {
            try store.edit(original) {
                $0.entityName = name
                $0.summary = promise
                $0.deadline = hasDeadline ? shownDeadline : nil
                $0.dollarAmount = amount
                $0.category = category
                $0.notes = notes.isEmpty ? nil : notes
                $0.screenshotAssetID = screenshotAssetID
            }
            return original
        }
        let commitment = try store.add(
            CommitmentDraft(
                entityName: name,
                summary: promise,
                fullText: pastedText ?? promise,
                deadline: hasDeadline ? shownDeadline : nil,
                dollarAmount: amount,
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
}
