import Foundation

/// Why a network operation did not finish. Stored with the queued item, shown
/// to the user, and used to decide whether trying again can help.
enum ServiceFailure: String, Codable, Sendable, CaseIterable, LocalizedError {
    case offline
    case signedOut = "signed_out"
    case subscriptionRequired = "subscription_required"
    case rateLimited = "rate_limited"
    case serviceUnavailable = "service_unavailable"
    case invalidRequest = "invalid_request"
    case badResponse = "bad_response"
    case notConfigured = "not_configured"
    case cancelled
    case unreadableImage = "unreadable_image"
    case photoUnavailable = "photo_unavailable"
    /// The Keychain or the local store refused, not the network.
    case deviceError = "device_error"

    /// The app may retry by itself. The rest wait for the user to act.
    var retriesAutomatically: Bool {
        switch self {
        case .offline, .rateLimited, .serviceUnavailable, .badResponse, .cancelled, .signedOut, .deviceError: true
        case .subscriptionRequired, .invalidRequest, .notConfigured, .unreadableImage, .photoUnavailable: false
        }
    }

    var errorDescription: String? { "\(title). \(nextStep)" }

    var title: String {
        switch self {
        case .offline: "You're offline"
        case .signedOut: "Couldn't confirm your account"
        case .subscriptionRequired: "Subscription not confirmed"
        case .rateLimited: "Too many requests"
        case .serviceUnavailable: "The service is unavailable"
        case .invalidRequest: "This text couldn't be analysed"
        case .badResponse: "Unexpected answer from the service"
        case .notConfigured: "Online features aren't set up in this build"
        case .cancelled: "Interrupted"
        case .unreadableImage: "No readable text"
        case .photoUnavailable: "The screenshot couldn't be loaded"
        case .deviceError: "Your device couldn't save this"
        }
    }

    var nextStep: String {
        switch self {
        case .offline: "It will be retried when you're back online."
        case .signedOut: "Check your connection and tap Retry. If this continues, use Restore Purchases in Settings."
        case .subscriptionRequired: "Open Settings, then Manage Subscription, and tap Restore Purchases."
        case .rateLimited: "It will be retried in a moment."
        case .serviceUnavailable: "It will be retried automatically. You can also tap Retry."
        case .invalidRequest: "Shorten or edit the text, or save it without AI."
        case .badResponse: "It will be retried automatically. You can also tap Retry."
        case .notConfigured: "You can keep using on-device detection."
        case .cancelled: "It will continue the next time you open Seddly."
        case .unreadableImage: "Try a sharper screenshot, or add the commitment by hand."
        case .photoUnavailable: "Check that it is still in Photos and that Seddly has access to it."
        case .deviceError: "Unlock your device, make sure it has free storage, and try again."
        }
    }
}

enum RetryPolicy {
    static let maxAttemptsPerCall = 3
    /// After this many failed runs an item stops retrying by itself. It stays
    /// in the queue with its reason and a Retry button.
    static let maxAutomaticRuns = 8

    static func failure(status: Int, code: APIErrorCode?) -> ServiceFailure {
        switch code {
        case .unauthorized: return .signedOut
        case .subscriptionRequired: return .subscriptionRequired
        case .invalidRequest, .notFound, .methodNotAllowed: return .invalidRequest
        case .rateLimited: return .rateLimited
        case .aiUnavailable, .internal: return .serviceUnavailable
        case nil: break
        }
        switch status {
        case 401: return .signedOut
        case 403: return .subscriptionRequired
        case 408, 429: return .rateLimited
        case 500...: return .serviceUnavailable
        case 400..<500: return .invalidRequest
        default: return .badResponse
        }
    }

    static func failure(urlErrorCode code: URLError.Code) -> ServiceFailure {
        switch code {
        case .cancelled: .cancelled
        case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData: .badResponse
        default: .offline
        }
    }

    /// Seconds to wait inside one call before attempt `attempt + 1`, or nil to
    /// give up and leave the item queued.
    static func delay(afterAttempt attempt: Int, failure: ServiceFailure, retryAfter: TimeInterval?) -> TimeInterval? {
        guard attempt < maxAttemptsPerCall else { return nil }
        switch failure {
        case .rateLimited:
            let wait = retryAfter ?? pow(2, Double(attempt))
            // Longer waits belong to the queue, not to a held connection.
            return wait <= 20 ? wait : nil
        case .serviceUnavailable, .badResponse:
            return pow(2, Double(attempt - 1))
        default:
            return nil
        }
    }

    /// Earliest time a failed queue item should run again by itself.
    static func nextRun(afterRuns runs: Int, failure: ServiceFailure, now: Date, retryAfter: TimeInterval? = nil) -> Date? {
        guard failure.retriesAutomatically, runs < maxAutomaticRuns else { return nil }
        switch failure {
        case .offline, .cancelled: return now
        default:
            let backoff = min(3_600, 30 * pow(2, Double(max(0, runs - 1))))
            return now.addingTimeInterval(max(backoff, retryAfter ?? 0))
        }
    }

    /// `Retry-After` in seconds. The HTTP-date form is not used by our backend.
    static func retryAfter(header: String?) -> TimeInterval? {
        header.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }.map { max(0, $0) }
    }
}
