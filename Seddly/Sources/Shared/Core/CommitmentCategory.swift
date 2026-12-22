import Foundation

enum CommitmentCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case housing
    case freelance
    case purchases
    case personal
    case medical
    case insurance
    case uncategorized

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .housing: "house"
        case .freelance: "briefcase"
        case .purchases: "cart"
        case .personal: "person"
        case .medical: "cross.case"
        case .insurance: "shield"
        case .uncategorized: "folder"
        }
    }

    var label: String {
        switch self {
        case .housing: String(localized: "Housing")
        case .freelance: String(localized: "Freelance")
        case .purchases: String(localized: "Purchases")
        case .personal: String(localized: "Personal")
        case .medical: String(localized: "Medical")
        case .insurance: String(localized: "Insurance")
        case .uncategorized: String(localized: "Uncategorized")
        }
    }
}
