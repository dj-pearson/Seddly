import EventKit
import Foundation
import Observation

/// Puts deadlines into the user's calendar, when they ask for it.
@MainActor
@Observable
final class CalendarService: CalendarEvents {
    enum CalendarError: LocalizedError {
        case noAccess, noDeadline, noCalendar

        var errorDescription: String? {
            switch self {
            case .noAccess: String(localized: "Seddly has no access to your calendar. Allow it in Settings, Privacy & Security, Calendars.")
            case .noDeadline: String(localized: "This commitment has no deadline. Add one first.")
            case .noCalendar: String(localized: "There is no calendar to add events to. Create one in the Calendar app first.")
            }
        }
    }

    @ObservationIgnored private let eventStore = EKEventStore()
    /// Asked each time, because the user can change it in Settings.
    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async -> Bool {
        do {
            // `EKEventStore` isn't Sendable, so its async variant can't be
            // called from the main actor.
            return try await withCheckedThrowingContinuation { continuation in
                eventStore.requestFullAccessToEvents { isGranted, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: isGranted) }
                }
            }
        } catch {
            AppLogger.general.error("Calendar access: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Adds an all-day event on the deadline and returns its identifier.
    func createEvent(for commitment: LocalCommitment) throws -> String {
        guard isAuthorized else { throw CalendarError.noAccess }
        guard commitment.deadline != nil else { throw CalendarError.noDeadline }
        guard let calendar = eventStore.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }

        let event = EKEvent(eventStore: eventStore)
        event.calendar = calendar
        // The morning before, at 9:00.
        event.addAlarm(EKAlarm(relativeOffset: -15 * 3_600))
        fill(event, from: commitment)
        try eventStore.save(event, span: .thisEvent)
        return event.eventIdentifier
    }

    /// Does nothing if the user already removed the event.
    func removeEvent(identifier: String) throws {
        guard isAuthorized else { throw CalendarError.noAccess }
        guard let event = eventStore.event(withIdentifier: identifier) else { return }
        try eventStore.remove(event, span: .thisEvent)
    }

    /// Does nothing if the user already removed the event.
    func updateEvent(identifier: String, commitment: LocalCommitment) throws {
        guard isAuthorized else { throw CalendarError.noAccess }
        guard let event = eventStore.event(withIdentifier: identifier) else { return }
        fill(event, from: commitment)
        try eventStore.save(event, span: .thisEvent)
    }

    private func fill(_ event: EKEvent, from commitment: LocalCommitment) {
        event.title = "\(commitment.entityName): \(commitment.summary)"
        event.isAllDay = true
        if let deadline = commitment.deadline {
            event.startDate = deadline
            event.endDate = deadline
        }
        var notes = String(localized: "Status: \(commitment.status.label)")
        if let amount = commitment.dollarAmount { notes += "\n" + String(localized: "Amount: \(amount.asDollars)") }
        if let text = commitment.notes, !text.isEmpty { notes += "\n\n\(text)" }
        event.notes = notes
        event.url = DeepLink.url(forCommitment: commitment.id)
    }
}
