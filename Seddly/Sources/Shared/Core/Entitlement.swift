import Foundation

enum SubscriptionTier: String, Codable, Comparable, Sendable, CaseIterable {
    case free
    case pro
    case proPlus

    private var rank: Int {
        switch self {
        case .free: 0
        case .pro: 1
        case .proPlus: 2
        }
    }

    static func < (lhs: SubscriptionTier, rhs: SubscriptionTier) -> Bool { lhs.rank < rhs.rank }

    var displayName: String {
        switch self {
        case .free: String(localized: "Free")
        case .pro: String(localized: "Pro")
        case .proPlus: String(localized: "Pro+")
        }
    }

    /// Active commitments the plan allows. Nil means no limit.
    var activeLimit: Int? { self == .free ? AppConstants.maxFreeCommitments : nil }

    init?(wireValue: String) {
        switch wireValue {
        case "free": self = .free
        case "pro": self = .pro
        case "pro_plus": self = .proPlus
        default: return nil
        }
    }
}

/// A verified StoreKit transaction reduced to what decides the tier.
struct EntitlementRecord: Equatable, Sendable {
    var productID: String
    var expiresAt: Date?
    var revokedAt: Date?
    var isInGracePeriod = false
}

enum EntitlementRules {
    static func tier(forProductID id: String) -> SubscriptionTier {
        switch id {
        case AppConstants.SubscriptionProductID.proMonthly, AppConstants.SubscriptionProductID.proYearly: .pro
        case AppConstants.SubscriptionProductID.proPlusMonthly, AppConstants.SubscriptionProductID.proPlusYearly: .proPlus
        default: .free
        }
    }

    static func isActive(_ record: EntitlementRecord, now: Date = .now) -> Bool {
        guard record.revokedAt == nil else { return false }
        guard let expiresAt = record.expiresAt else { return true }
        return expiresAt > now || record.isInGracePeriod
    }

    /// Highest tier any active record grants.
    static func tier(from records: [EntitlementRecord], now: Date = .now) -> SubscriptionTier {
        records.filter { isActive($0, now: now) }.map { tier(forProductID: $0.productID) }.max() ?? .free
    }

    /// The transaction to present to the server: the one granting the most.
    static func best(_ records: [EntitlementRecord], now: Date = .now) -> EntitlementRecord? {
        records.filter { isActive($0, now: now) }.max {
            let a = tier(forProductID: $0.productID)
            let b = tier(forProductID: $1.productID)
            if a != b { return a < b }
            return ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture)
        }
    }

    enum TierChange: Equatable, Sendable {
        case none
        case upgraded(from: SubscriptionTier, to: SubscriptionTier)
        case downgraded(from: SubscriptionTier, to: SubscriptionTier)
    }

    /// `previous` is the tier persisted from the last launch, so a lapse while
    /// the app was closed is still noticed.
    static func change(from previous: SubscriptionTier?, to current: SubscriptionTier) -> TierChange {
        guard let previous, previous != current else { return .none }
        return previous < current
            ? .upgraded(from: previous, to: current)
            : .downgraded(from: previous, to: current)
    }
}
