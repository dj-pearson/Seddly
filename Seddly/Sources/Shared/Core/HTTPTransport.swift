import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One HTTP exchange. Everything the app sends goes through this, so tests can
/// replace the network.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Uses the system's certificate validation (App Transport Security, TLS 1.3 for
/// Supabase). There is no certificate pinning: the pins that used to be here
/// could never match, and pins nobody rotates cut every installed app off when
/// the provider renews its certificate.
struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    /// A session applies the stricter of its own timeout and the request's, so
    /// this has to be above the longest one any call sets.
    static let longestTimeout: TimeInterval = 180

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = longestTimeout
        return configuration
    }

    init() { session = URLSession(configuration: Self.configuration()) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError(.badResponse) }
        return (data, http)
    }
}

/// A failed backend call, reduced to what callers act on.
struct BackendError: LocalizedError, Equatable, Sendable {
    var failure: ServiceFailure
    var retryAfter: TimeInterval?
    /// HTTP status, when there was a response. For logs.
    var status: Int?
    /// The row an upload was refused for, because its id is another account's.
    var takenID: UUID?

    init(_ failure: ServiceFailure, retryAfter: TimeInterval? = nil, status: Int? = nil, takenID: UUID? = nil) {
        self.failure = failure
        self.retryAfter = retryAfter
        self.status = status
        self.takenID = takenID
    }

    /// Any thrown error as a `BackendError`. Labelled, because `ServiceFailure` is
    /// an `Error` too and would otherwise match both initialisers.
    init(wrapping error: any Error) {
        switch error {
        case let error as BackendError: self = error
        case let error as ServiceFailure: self.init(error)
        case is CancellationError: self.init(.cancelled)
        case let error as URLError: self.init(RetryPolicy.failure(urlErrorCode: error.code))
        case is DecodingError: self.init(.badResponse)
        default: self.init(.deviceError)
        }
    }

    var errorDescription: String? { "\(failure.title). \(failure.nextStep)" }
}

struct BackendConfiguration: Equatable, Sendable {
    var url: URL
    var anonKey: String
    /// Base of the edge functions; normally `<url>/functions/v1`.
    var functionsURL: URL

    init(url: URL, anonKey: String, functionsURL: URL? = nil) {
        self.url = url
        self.anonKey = anonKey
        self.functionsURL = functionsURL ?? url.appendingPathComponent("functions/v1")
    }
}
