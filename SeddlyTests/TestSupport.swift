import Foundation
import SwiftData
@testable import Seddly

enum TestStore {
    /// An empty store with the app's own schema. The context keeps it alive.
    static func context() throws -> ModelContext {
        ModelContext(try SharedModelContainer.inMemory())
    }

    static func days(_ count: Int, from date: Date = .now) -> Date {
        Calendar.current.date(byAdding: .day, value: count, to: date) ?? date
    }
}
