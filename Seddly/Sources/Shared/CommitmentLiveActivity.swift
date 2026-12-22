#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// The Live Activity for the commitment that is due next. The app starts it and
/// the widget extension draws it.
struct CommitmentActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var summary: String
        /// The moment it becomes overdue.
        var deadline: Date
    }

    let commitmentID: String
    let entityName: String
}
#endif
