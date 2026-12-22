import Foundation

/// Drafts a letter that lists what is still open.
///
/// It states what the user recorded and asks for an answer. It makes no legal
/// claims and no threats, because rights differ by place and the app can't
/// check them. English only: another language needs its own wording.
enum EscalationTemplateService {
    static let categories = CommitmentCategory.allCases.filter { $0 != .uncategorized && $0 != .personal }

    /// Open and disputed items, oldest first.
    static func included(from entity: LocalEntity) -> [LocalCommitment] {
        entity.commitments
            .filter { $0.isOpen || $0.status == .disputed }
            .sorted { $0.createdAt < $1.createdAt }
    }

    static func generateLetter(
        for entity: LocalEntity, category: CommitmentCategory, senderName: String, date: Date = .now
    ) -> String {
        func long(_ date: Date) -> String {
            date.formatted(.dateTime.month(.wide).day().year().locale(Locale(identifier: "en_US")))
        }
        let sender = senderName.isEmpty ? "" : "From: \(senderName)\n"
        var letter = """
            \(long(date))

            To: \(entity.name)
            \(sender)Re: \(subject(for: category))

            \(opening(for: category))

            According to my records, these items are still open:


            """
        for (index, commitment) in included(from: entity).enumerated() {
            letter += "\(index + 1). \(commitment.summary)\n"
            letter += "   Recorded: \(long(commitment.createdAt))\n"
            if let deadline = commitment.deadline {
                let isLate = commitment.isOverdue ? " (passed)" : ""
                letter += "   Deadline: \(long(deadline))\(isLate)\n"
            }
            if let amount = commitment.dollarAmount { letter += "   Amount: \(amount.asDollars)\n" }
            letter += "\n"
        }
        letter += """
            Please reply in writing with the date by which each item will be done. If you see any of this \
            differently, please tell me what your records show.

            Sincerely,
            \(senderName)
            """
        return letter
    }

    private static func subject(for category: CommitmentCategory) -> String {
        switch category {
        case .housing: "Open repairs and other commitments for my home"
        case .freelance: "Open payments and deliverables"
        case .purchases: "Open commitments about my purchase"
        case .medical: "Open commitments about my care, billing or appointments"
        case .insurance: "Open commitments about my claim"
        case .personal, .uncategorized: "Open commitments"
        }
    }

    private static func opening(for category: CommitmentCategory) -> String {
        switch category {
        case .housing: "I am writing as your tenant about commitments made to me about my home."
        case .freelance: "I am writing about payments and other commitments from our work together."
        case .purchases: "I am writing about commitments made to me when I bought from you or contacted you afterwards."
        case .medical: "I am writing about commitments your office made to me."
        case .insurance: "I am writing about commitments made to me while my claim was handled."
        case .personal, .uncategorized: "I am writing about commitments made to me."
        }
    }
}
