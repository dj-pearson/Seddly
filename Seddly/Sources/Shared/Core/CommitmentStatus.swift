import Foundation

enum CommitmentStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case pending
    case fulfilled
    case overdue
    case disputed
    case dismissed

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

    var label: String {
        switch self {
        case .pending: "Pending"
        case .fulfilled: "Fulfilled"
        case .overdue: "Overdue"
        case .disputed: "Disputed"
        case .dismissed: "Dismissed"
        }
    }
}
