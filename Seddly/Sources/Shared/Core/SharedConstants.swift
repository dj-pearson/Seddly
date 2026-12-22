import Foundation

enum AppConstants {
    static let appGroupIdentifier = "group.com.pearsonmedia.Seddly"
    static let backgroundTaskIdentifier = "com.pearsonmedia.Seddly.screenshot-refresh"

    /// Starts the identifiers of shared images, which are not in the photo
    /// library.
    static let sharedItemPrefix = "share-"

    static let maxFreeCommitments = 5
    static let defaultConfidenceThreshold = 40

    enum SubscriptionProductID {
        static let proMonthly = "com.pearsonmedia.Seddly.pro.monthly"
        static let proYearly = "com.pearsonmedia.Seddly.pro.yearly"
        static let proPlusMonthly = "com.pearsonmedia.Seddly.proplus.monthly"
        static let proPlusYearly = "com.pearsonmedia.Seddly.proplus.yearly"
    }
}
