import Foundation

enum CommitmentStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case pending
    case fulfilled
    case overdue
    case disputed
    case dismissed

    /// What the user can choose. "Overdue" follows from the deadline.
    static let choices: [CommitmentStatus] = [.pending, .fulfilled, .disputed, .dismissed]

    var id: String { rawValue }

    /// An open commitment still needs something from the other party. Overdue
    /// items are open: every surface that lists or counts work to chase uses
    /// this, never a bare `== .pending`.
    var isOpen: Bool {
        switch self {
        case .pending, .overdue: true
        case .fulfilled, .disputed, .dismissed: false
        }
    }

    /// Kept or given up. Everything else is active and counts towards the free
    /// limit.
    var isFinished: Bool {
        switch self {
        case .fulfilled, .dismissed: true
        case .pending, .overdue, .disputed: false
        }
    }

    var label: String {
        switch self {
        case .pending: String(localized: "Pending")
        case .fulfilled: String(localized: "Fulfilled")
        case .overdue: String(localized: "Overdue")
        case .disputed: String(localized: "Disputed")
        case .dismissed: String(localized: "Dismissed")
        }
    }

    var icon: String {
        switch self {
        case .pending: "clock"
        case .fulfilled: "checkmark.circle"
        case .overdue: "exclamationmark.triangle"
        case .disputed: "questionmark.circle"
        case .dismissed: "minus.circle"
        }
    }
}
