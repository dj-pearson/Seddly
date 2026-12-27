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
    /// What the form showed at first. Only what differs is written, because a
    /// sync may have changed the rest while the form was open.
    private var shown: Values?
    /// The empty form, to tell whether a new one has been filled in.
    private var blank: Values?
    private let locale: Locale
    /// The whole message, when the form was filled from copied text.
    private var pastedText: String?

    static let entityNameMaxLength = 100
    static let summaryMaxLength = 500

    init(editing original: LocalCommitment? = nil, locale: Locale = .current) {
        self.original = original
        self.locale = locale
        guard let original else {
            blank = values
            return
        }
        entityName = original.entityName
        summary = original.summary
        deadline = original.deadline
        hasDeadline = original.deadline != nil
        dollarAmount = original.dollarAmount.map(text) ?? ""
        notes = original.notes ?? ""
        category = original.category
        screenshotAssetID = original.screenshotAssetID
        shown = values
    }

    private struct Values: Equatable {
        var entityName: String
        var summary: String
        var deadline: Date?
        var amount: Decimal?
        var category: CommitmentCategory
        var notes: String?
        var screenshotAssetID: String?
    }

    /// The form as it would be saved.
    private var values: Values {
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return Values(
            entityName: entityName.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            deadline: hasDeadline ? shownDeadline : nil,
            amount: amount, category: category, notes: notes.isEmpty ? nil : notes,
            screenshotAssetID: screenshotAssetID
        )
    }

    /// Without group separators, which are the harder part to type over.
    private func text(for amount: Decimal) -> String {
        amount.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(locale))
    }

    /// True once something was typed or chosen, so closing the form would
    /// lose it.
    var hasChanges: Bool { values != (shown ?? blank) }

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
        let new = values
        if let original, let shown {
            try store.edit(original) {
                if new.entityName != shown.entityName { $0.entityName = new.entityName }
                if new.summary != shown.summary { $0.summary = new.summary }
                if new.deadline != shown.deadline { $0.deadline = new.deadline }
                if new.amount != shown.amount { $0.dollarAmount = new.amount }
                if new.category != shown.category { $0.category = new.category }
                if new.notes != shown.notes { $0.notes = new.notes }
                if new.screenshotAssetID != shown.screenshotAssetID { $0.screenshotAssetID = new.screenshotAssetID }
            }
            return original
        }
        let commitment = try store.add(
            CommitmentDraft(
                entityName: new.entityName,
                summary: new.summary,
                fullText: pastedText ?? new.summary,
                deadline: new.deadline,
                dollarAmount: new.amount,
                source: .manual,
                category: new.category,
                screenshotAssetID: new.screenshotAssetID,
                notes: new.notes
            ),
            in: context
        )
        ClassifierFeedbackService.recordManualAddition()
        return commitment
    }
}
