import SwiftUI

extension Binding {
    /// A binding to state of a view.
    ///
    /// SwiftUI declares the closures of `init(get:set:)` as Sendable, so they
    /// don't take over the view's main-actor isolation. These do.
    @MainActor
    init(read: @escaping @MainActor () -> Value, write: @escaping @MainActor (Value) -> Void) {
        self.init(get: read, set: write)
    }
}
