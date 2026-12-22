import Foundation

/// The history a plan shows. Older finished commitments are hidden, never
/// deleted, and stay in exports. Anything still active is always shown: it
/// counts towards the free limit, so people must be able to reach and close it.
enum HistoryRules {
    /// Nil means everything.
    static func days(for tier: SubscriptionTier) -> Int? {
        switch tier {
        case .free: 30
        case .pro: 365
        case .proPlus: nil
        }
    }

    static func isShown(
        status: CommitmentStatus, createdAt: Date, tier: SubscriptionTier,
        now: Date = .now, calendar: Calendar = .current
    ) -> Bool {
        guard status.isFinished, let days = days(for: tier) else { return true }
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? .distantPast
        return createdAt >= cutoff
    }
}
