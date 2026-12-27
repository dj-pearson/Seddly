import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Authenticated calls to Supabase: headers, one token refresh after a 401,
/// short retries, and errors reduced to a `ServiceFailure`.
struct BackendClient: Sendable {
    /// Longest text the extraction function accepts, in UTF-16 units because
    /// the server measures a JavaScript string.
    static let maxTextLength = 10_000

    var configuration: BackendConfiguration?
    var auth: AuthService
    var transport: any HTTPTransport
    /// Set for work that belongs to one user. See `acting(as:)`.
    private(set) var userID: String?
    var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    init(
        configuration: BackendConfiguration?,
        auth: AuthService,
        transport: any HTTPTransport = URLSessionTransport()
    ) {
        self.configuration = configuration
        self.auth = auth
        self.transport = transport
    }

    /// The same client, but only for this user. Its calls fail once somebody
    /// else is signed in, so rows of one account never reach another.
    func acting(as userID: String) -> BackendClient {
        var client = self
        client.userID = userID
        return client
    }

    // MARK: - Functions

    /// - Parameter capturedAt: when the screenshot was taken. Sent as a day in
    ///   `timeZone`, so relative deadlines are read from that day.
    func extractCommitments(
        from text: String, capturedAt: Date = .now, timeZone: TimeZone = .current
    ) async throws -> [ExtractedCommitment] {
        guard text.utf16.count <= Self.maxTextLength else { throw BackendError(.invalidRequest) }
        let request = ExtractionRequest(text: text, capturedAt: capturedAt, timeZone: timeZone)
        let data = try await call(.function("extract-commitments"), body: JSONEncoder().encode(request), timeout: 60)
        return try decode(ExtractionResponse.self, data).commitments
    }

    func disputeSummary(_ request: DisputeSummaryRequest) async throws -> String {
        let data = try await call(
            .function("generate-dispute-summary"), body: JSONEncoder().encode(request), timeout: 130
        )
        return try decode(DisputeSummaryResponse.self, data).summary
    }

    func verifyPurchase(signedTransaction: String) async throws -> VerifyPurchaseResponse {
        let body = try JSONEncoder().encode(VerifyPurchaseRequest(signedTransaction: signedTransaction))
        return try decode(VerifyPurchaseResponse.self, try await call(.function("verify-purchase"), body: body))
    }

    /// Returns only when the server confirms that nothing is left.
    func deleteAccount(appleAuthorizationCode code: String?) async throws -> DeleteAccountResponse {
        let body = try code.map { try JSONEncoder().encode(DeleteAccountRequest(appleAuthorizationCode: $0)) }
        let data = try await call(.function("delete-account"), method: "DELETE", body: body, timeout: 60)
        let response = try decode(DeleteAccountResponse.self, data)
        guard response.deleted else { throw BackendError(.serviceUnavailable) }
        return response
    }

    func registerDevice(token: String) async throws {
        _ = try await call(
            .rest("rpc/register_device_token"), body: JSONEncoder().encode(RegisterDeviceRequest(token: token))
        )
    }

    // MARK: - Tables

    /// Upserts and returns the stored rows with their server timestamps.
    func push<Row: Codable & Sendable>(_ rows: [Row], table: String) async throws -> [Row] {
        let data = try await call(
            .rest(table),
            query: [URLQueryItem(name: "on_conflict", value: "id")],
            headers: ["Prefer": "resolution=merge-duplicates,return=representation"],
            body: JSONEncoder().encode(rows)
        )
        return try decode([Row].self, data)
    }

    /// The server ignores the time and stamps its own.
    func delete(_ ids: [UUID], table: String, at date: Date) async throws {
        guard !ids.isEmpty else { return }
        let list = ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
        _ = try await call(
            .rest(table),
            method: "PATCH",
            query: [URLQueryItem(name: "id", value: "in.(\(list))")],
            headers: ["Prefer": "return=minimal"],
            body: JSONEncoder().encode(["deleted_at": WireDate.string(date)])
        )
    }

    func pull<Row: Decodable & Sendable>(
        _ type: Row.Type, table: String, cursor: SyncRules.Cursor?, offset: Int
    ) async throws -> [Row] {
        let data = try await call(
            .rest(table), method: "GET", query: SyncRules.pullQuery(table: table, cursor: cursor, offset: offset)
        )
        return try decode([Row].self, data)
    }

    func purgedIDs(after cursor: SyncRules.Cursor?, offset: Int) async throws -> [PurgedID] {
        let data = try await call(
            .rest("purged_ids"), method: "GET", query: SyncRules.purgedQuery(cursor: cursor, offset: offset)
        )
        return try decode([PurgedID].self, data)
    }

    // MARK: - Core

    enum Endpoint: Sendable {
        case function(String)
        case rest(String)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw BackendError(.badResponse) }
    }

    private func call(
        _ endpoint: Endpoint,
        method: String = "POST",
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 30
    ) async throws -> Data {
        guard let configuration else { throw BackendError(.notConfigured) }
        let base = switch endpoint {
        case .function(let name): configuration.functionsURL.appendingPathComponent(name)
        case .rest(let path): configuration.url.appendingPathComponent("rest/v1").appendingPathComponent(path)
        }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw BackendError(.notConfigured) }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        do {
            return try await perform(request)
        } catch {
            throw BackendError(wrapping: error)
        }
    }

    private func perform(_ original: URLRequest) async throws -> Data {
        var token = try await auth.accessToken(for: userID)
        var didRefresh = false
        var attempt = 1
        while true {
            try Task.checkCancellation()
            var request = original
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await transport.send(request)
            } catch let error as URLError {
                guard let delay = RetryPolicy.delay(afterAttempt: attempt, urlErrorCode: error.code) else { throw error }
                attempt += 1
                try await sleep(delay)
                continue
            }
            let status = response.statusCode
            if (200..<300).contains(status) {
                // Somebody else may have signed in while this was on its way.
                if let userID, try await auth.identity()?.userID != userID { throw BackendError(.signedOut) }
                return data
            }

            if status == 401, !didRefresh {
                didRefresh = true
                token = try await auth.accessToken(replacing: token, for: userID)
                continue
            }

            let failure = RetryPolicy.failure(status: status, code: APIErrorCode(body: data))
            let retryAfter = RetryPolicy.retryAfter(header: response.value(forHTTPHeaderField: "Retry-After"))
            guard let delay = RetryPolicy.delay(afterAttempt: attempt, status: status, retryAfter: retryAfter) else {
                let taken = status == 409 ? try? JSONDecoder().decode(TakenID.self, from: data) : nil
                throw BackendError(failure, retryAfter: retryAfter, status: status, takenID: taken?.id)
            }
            attempt += 1
            try await sleep(delay)
        }
    }
}
