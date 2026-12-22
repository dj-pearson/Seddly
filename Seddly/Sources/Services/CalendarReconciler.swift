import Foundation
import SwiftData

@MainActor
protocol CalendarEvents: AnyObject {
    func createEvent(for commitment: LocalCommitment) throws -> String
    func updateEvent(identifier: String, commitment: LocalCommitment) throws
    func removeEvent(identifier: String) throws
}

/// Brings calendar events in line with the ledger after every save, whether the
/// change came from a swipe, the detail screen, the watch, Siri, a widget, a
/// bulk edit or another device.
@MainActor
final class CalendarReconciler {
    private let events: any CalendarEvents
    /// Told to the user once, not after every later change.
    private var reported: Set<UUID> = []

    init(events: any CalendarEvents) { self.events = events }

    /// Returns a message if an event couldn't be changed. It is tried again
    /// after the next save.
    ///
    /// - Parameter reportsErrors: false when the user didn't just do something.
    func reconcile(in context: ModelContext, reportsErrors: Bool) -> String? {
        var message: String?
        var hasChanged = false
        let descriptor = FetchDescriptor<LocalCommitment>(
            predicate: #Predicate { $0.calendarEventID != nil || $0.returnsToCalendar }
        )
        do {
            for commitment in try context.fetch(descriptor) {
                do {
                    if try apply(to: commitment) { hasChanged = true }
                } catch {
                    AppLogger.general.error("Calendar: \(error.localizedDescription, privacy: .public)")
                    guard reportsErrors, reported.insert(commitment.id).inserted else { continue }
                    message = String(localized: "Your calendar wasn't changed: \(error.localizedDescription)")
                }
            }
            // Only on this device, so nothing is synced.
            if hasChanged { try context.save() }
        } catch {
            AppLogger.general.error("Calendar state: \(error.localizedDescription, privacy: .public)")
            if reportsErrors { message = String(localized: "Your calendar wasn't changed: \(error.localizedDescription)") }
        }
        return message
    }

    private func apply(to commitment: LocalCommitment) throws -> Bool {
        let action = CalendarRules.action(
            hasEvent: commitment.calendarEventID != nil,
            returnsOnReopen: commitment.returnsToCalendar,
            isFinished: commitment.status.isFinished,
            hasDeadline: commitment.deadline != nil,
            isChanged: commitment.calendarEventVersion != commitment.updatedAt
        )
        switch action {
        case .none:
            return false
        case .create:
            commitment.linkCalendarEvent(try events.createEvent(for: commitment))
        case .update:
            guard let id = commitment.calendarEventID else { return false }
            try events.updateEvent(identifier: id, commitment: commitment)
            commitment.linkCalendarEvent(id)
        case .remove:
            guard let id = commitment.calendarEventID else { return false }
            try events.removeEvent(identifier: id)
            commitment.linkCalendarEvent(nil)
            commitment.returnsToCalendar = commitment.status.isFinished
        }
        return true
    }
}
