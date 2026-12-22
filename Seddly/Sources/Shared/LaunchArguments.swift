import Foundation

/// What the UI tests pass to the app. Always off in release builds.
enum LaunchArguments {
    /// A fresh app: settings cleared, a store in memory, no server and no
    /// permission prompts.
    static let isUITesting = has("--uitesting")
    /// With `isUITesting`: starts with a few commitments.
    static let hasSampleData = isUITesting && has("--sample-data")

    private static func has(_ argument: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(argument)
        #else
        false
        #endif
    }
}
