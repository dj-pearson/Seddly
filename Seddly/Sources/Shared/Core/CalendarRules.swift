import Foundation

/// What has to happen to a commitment's calendar event. Decided from the
/// commitment alone, so it doesn't matter where the change was made.
enum CalendarRules {
    enum Action: Equatable, Sendable {
        case none, create, update, remove
    }

    /// - Parameters:
    ///   - returnsOnReopen: the event was removed because the commitment was
    ///     finished, so an undo has to bring it back.
    ///   - isChanged: the commitment is newer than its event. Otherwise the event
    ///     is left alone, because the user may have moved it.
    static func action(
        hasEvent: Bool, returnsOnReopen: Bool, isFinished: Bool, hasDeadline: Bool, isChanged: Bool
    ) -> Action {
        let belongs = !isFinished && hasDeadline
        if hasEvent {
            guard belongs else { return .remove }
            return isChanged ? .update : .none
        }
        return belongs && returnsOnReopen ? .create : .none
    }
}
