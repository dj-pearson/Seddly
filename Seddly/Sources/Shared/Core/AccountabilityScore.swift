import Foundation

/// How reliably someone keeps their promises, based only on commitments with a
/// known outcome. There is no score until at least one has been kept or missed:
/// pending items are not evidence either way.
struct AccountabilityScore: Equatable, Sendable {
    var fulfilled: Int
    var overdue: Int

    var resolved: Int { fulfilled + overdue }

    var value: Int? {
        guard resolved > 0 else { return nil }
        let base = Double(fulfilled) / Double(resolved) * 100
        let penalty = Double(overdue) / Double(resolved) * 30
        return max(0, min(100, Int(base - penalty)))
    }

    var grade: String? {
        guard let value else { return nil }
        switch value {
        case 90...: return "A"
        case 80..<90: return "B"
        case 70..<80: return "C"
        case 60..<70: return "D"
        default: return "F"
        }
    }
}
