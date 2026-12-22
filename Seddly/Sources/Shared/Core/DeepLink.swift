import Foundation

/// Links the app can open.
enum DeepLink: Equatable, Sendable {
    case commitment(UUID)
    /// seddly.com/c/<prefix>: share links carry a shortened id.
    case commitmentPrefix(String)
    case ledger
    case reviewQueue
    case subscription

    static let scheme = "seddly"
    private static let webHosts: Set<String> = ["seddly.com", "www.seddly.com"]

    init?(url: URL) {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        switch scheme {
        case Self.scheme:
            switch url.host?.lowercased() {
            case "commitment":
                guard let raw = path.first, let link = Self.commitment(raw) else { return nil }
                self = link
            case "ledger": self = .ledger
            case "review": self = .reviewQueue
            case "subscription": self = .subscription
            default: return nil
            }
        case "https":
            guard let host = url.host?.lowercased(), Self.webHosts.contains(host),
                  path.count == 2, path[0] == "c", let link = Self.commitment(path[1]) else { return nil }
            self = link
        default:
            return nil
        }
    }

    static func url(forCommitment id: UUID) -> URL? {
        URL(string: "\(scheme)://commitment/\(id.uuidString.lowercased())")
    }

    private static func commitment(_ raw: String) -> DeepLink? {
        if let id = UUID(uuidString: raw) { return .commitment(id) }
        let prefix = raw.lowercased()
        guard (8...36).contains(prefix.count), prefix.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return nil }
        return .commitmentPrefix(prefix)
    }

    func matches(_ id: UUID) -> Bool {
        switch self {
        case .commitment(let target): target == id
        case .commitmentPrefix(let prefix): id.uuidString.lowercased().hasPrefix(prefix)
        case .ledger, .reviewQueue, .subscription: false
        }
    }
}
