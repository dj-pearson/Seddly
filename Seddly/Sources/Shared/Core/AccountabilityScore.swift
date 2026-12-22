import Foundation

/// How many promises someone kept, counting only those with a known outcome.
/// There is no rate until at least one was kept or missed: pending items are
/// not evidence either way. It is a plain share, without a grade, so that anyone
/// can check it against the list.
struct AccountabilityScore: Equatable, Sendable {
    var fulfilled: Int
    var overdue: Int

    var resolved: Int { fulfilled + overdue }

    var rate: Double? { resolved > 0 ? Double(fulfilled) / Double(resolved) : nil }
}
