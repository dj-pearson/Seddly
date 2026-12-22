import Foundation

/// Sorts screenshots before the promise rules run.
enum ClassifierService {
    enum ScreenshotCategory: String, Sendable {
        case conversation
        case receipt
        case termsAgreement = "terms_agreement"
        case uiScreenshot = "ui_screenshot"
        case memeImage = "meme_image"
        case other

        var shouldProcess: Bool {
            switch self {
            case .conversation, .receipt, .termsAgreement:
                true
            case .uiScreenshot, .memeImage, .other:
                false
            }
        }
    }

    /// Decides from the recognised text whether a screenshot can hold a
    /// promise. Images without text never can.
    static func classify(text: String) -> ScreenshotCategory {
        let lowercased = text.lowercased()
        let lineCount = text.components(separatedBy: .newlines).count

        // Receipt/confirmation indicators
        let receiptSignals = ["order confirmation", "receipt", "transaction", "payment",
                              "invoice", "total:", "subtotal", "amount paid", "order #"]
        if receiptSignals.contains(where: { lowercased.contains($0) }) {
            return .receipt
        }

        // Terms/agreement indicators
        let termsSignals = ["terms of service", "privacy policy", "i agree", "terms and conditions",
                            "by signing", "agreement", "contract", "clause", "effective date"]
        if termsSignals.contains(where: { lowercased.contains($0) }) {
            return .termsAgreement
        }

        // Conversation indicators — messages tend to have short lines and multiple speakers
        let conversationSignals = ["imessage", "whatsapp", "messenger", "delivered", "read",
                                   "sent from", "reply", "typing"]
        let hasConversationSignals = conversationSignals.contains(where: { lowercased.contains($0) })
        let hasShortLines = lineCount > 3

        if hasConversationSignals || (hasShortLines && lineCount > 5) {
            return .conversation
        }

        // If there's substantial text, default to conversation (most screenshots with text are)
        if text.count > 50 {
            return .conversation
        }

        return .other
    }
}
