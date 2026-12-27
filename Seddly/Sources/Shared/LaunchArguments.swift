import Foundation

/// What the UI tests pass to the app. Always off in release builds.
enum LaunchArguments {
    /// A fresh app: settings cleared, a store in memory, no server and no
    /// permission prompts.
    static let isUITesting = has("--uitesting")
    /// With `isUITesting`: starts with a few commitments.
    static let hasSampleData = isUITesting && has("--sample-data")
    /// With `isUITesting`: the fuller set the App Store screenshots show.
    static let hasDemoData = isUITesting && has("--demo-data")
    /// With `isUITesting`: acts as if this plan was bought, as in
    /// `--demo-tier proPlus`. StoreKit isn't asked.
    static let demoTier: SubscriptionTier? = isUITesting ? value(after: "--demo-tier").flatMap { SubscriptionTier(rawValue: $0) } : nil
    /// With `isUITesting`: the paywall shows `Seddly.storekit`'s plans without
    /// asking StoreKit, which a UI test can't point at that file.
    static let hasDemoPlans = isUITesting && has("--demo-plans")
    /// With `isUITesting`: dark mode, whatever the device uses.
    static let isDark = isUITesting && has("--demo-dark")

    private static func has(_ argument: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(argument)
        #else
        false
        #endif
    }

    private static func value(after argument: String) -> String? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: argument), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
        #else
        nil
        #endif
    }
}
