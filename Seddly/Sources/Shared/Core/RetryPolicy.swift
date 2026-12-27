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
    /// 422 `model_output_invalid`: the AI answered, but not with anything
    /// usable. Asking again gives the same answer, so this one is final.
    case modelOutputInvalid = "model_output_invalid"

    /// The app may retry by itself. The rest wait for the user to act.
    var retriesAutomatically: Bool {
        switch self {
        case .offline, .rateLimited, .serviceUnavailable, .badResponse, .cancelled, .signedOut, .deviceError: true
        case .subscriptionRequired, .invalidRequest, .notConfigured, .unreadableImage, .photoUnavailable,
             .modelOutputInvalid: false
        }
    }

    var errorDescription: String? { "\(title). \(nextStep)" }

    var title: String {
        switch self {
        case .offline: String(localized: "You're offline")
        case .signedOut: String(localized: "Couldn't confirm your account")
        case .subscriptionRequired: String(localized: "Subscription not confirmed")
        case .rateLimited: String(localized: "Too many requests")
        case .serviceUnavailable: String(localized: "The service is unavailable")
        case .invalidRequest: String(localized: "This text couldn't be analysed")
        case .badResponse: String(localized: "Unexpected answer from the service")
        case .notConfigured: String(localized: "Online features aren't set up in this build")
        case .cancelled: String(localized: "Interrupted")
        case .unreadableImage: String(localized: "No readable text")
        case .photoUnavailable: String(localized: "The screenshot couldn't be loaded")
        case .deviceError: String(localized: "Your device couldn't save this")
        case .modelOutputInvalid: String(localized: "Couldn't read this one")
        }
    }

    var nextStep: String {
        switch self {
        case .offline: String(localized: "It will be retried when you're back online.")
        case .signedOut: String(localized: "Check your connection and tap Try again. If this continues, open Settings, then Subscription, and tap Restore purchases.")
        case .subscriptionRequired: String(localized: "Open Settings, then Subscription, and tap Restore purchases.")
        case .rateLimited: String(localized: "It will be retried in a moment.")
        case .serviceUnavailable: String(localized: "It will be retried automatically. You can also tap Try again.")
        case .invalidRequest: String(localized: "Shorten or edit the text, or save it without AI.")
        case .badResponse: String(localized: "It will be retried automatically. You can also tap Try again.")
        case .notConfigured: String(localized: "You can keep using on-device detection.")
        case .cancelled: String(localized: "It will continue the next time you open Seddly.")
        case .unreadableImage: String(localized: "Try a sharper screenshot, or add the commitment by hand.")
        case .photoUnavailable: String(localized: "Check that it is still in Photos and that Seddly has access to it.")
        case .deviceError: String(localized: "Unlock your device, make sure it has free storage, and try again.")
        case .modelOutputInvalid: String(localized: "The AI couldn't make sense of this text. Add the commitment by hand, or save it without AI.")
        }
    }
}

enum RetryPolicy {
    static let maxAttemptsPerCall = 3
    /// The statuses worth repeating within one call (docs/BACKEND_CONTRACT.md).
    /// Every other 4xx is final, including 422 `model_output_invalid`; a 401
    /// is handled by one token refresh instead.
    static let retriedStatuses: Set<Int> = [429, 500, 502, 503, 504]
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
        case .modelOutputInvalid: return .modelOutputInvalid
        case nil: break
        }
        switch status {
        case 422: return .modelOutputInvalid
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
        // Connected, but no answer in time. The server may have done the work,
        // so this counts as an attempt and waits before the next one.
        case .timedOut: .serviceUnavailable
        case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData: .badResponse
        default: .offline
        }
    }

    /// Seconds to wait inside one call before attempt `attempt + 1` after an
    /// HTTP error, or nil to give up and leave the item to the queue.
    static func delay(afterAttempt attempt: Int, status: Int, retryAfter: TimeInterval?) -> TimeInterval? {
        guard attempt < maxAttemptsPerCall, retriedStatuses.contains(status) else { return nil }
        let wait = retryAfter ?? (status == 429 ? pow(2, Double(attempt)) : pow(2, Double(attempt - 1)))
        // Longer waits belong to the queue, not to a held connection.
        return wait <= 20 ? wait : nil
    }

    /// The same after a request that got no answer. Only a dropped or refused
    /// connection is repeated: no connection at all won't come back in a
    /// second, and a timeout already waited long enough.
    static func delay(afterAttempt attempt: Int, urlErrorCode code: URLError.Code) -> TimeInterval? {
        guard attempt < maxAttemptsPerCall else { return nil }
        switch code {
        case .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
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
