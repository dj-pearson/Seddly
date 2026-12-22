import Foundation

enum CommitmentSource: String, Codable, CaseIterable, Sendable {
    case auto
    case manual
    case shareSheet

    /// Value the database accepts. The local raw value differs for historical
    /// reasons, so every network payload goes through this mapping.
    var wireValue: String {
        switch self {
        case .auto: "auto"
        case .manual: "manual"
        case .shareSheet: "share_sheet"
        }
    }

    init?(wireValue: String) {
        switch wireValue {
        case "auto": self = .auto
        case "manual": self = .manual
        case "share_sheet": self = .shareSheet
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .auto: String(localized: "Found in a screenshot")
        case .manual: String(localized: "Added by hand")
        case .shareSheet: String(localized: "Shared to Seddly")
        }
    }
}
