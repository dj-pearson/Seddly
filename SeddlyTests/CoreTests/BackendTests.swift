import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

/// Answers requests from a script and records them.
actor FakeTransport: HTTPTransport {
    typealias Handler = @Sendable (URLRequest, Int) throws -> (Int, String, [String: String])

    private(set) var requests: [URLRequest] = []
    private let delay: Duration
    private let handler: Handler

    init(delay: Duration = .zero, _ handler: @escaping Handler) {
        self.delay = delay
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body, headers) = try handler(request, requests.count)
        if delay > .zero { try await Task.sleep(for: delay) }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        return (Data(body.utf8), response)
    }

    var paths: [String] {
        requests.map { ($0.url?.path ?? "") + ($0.url?.query.map { "?" + $0 } ?? "") }
    }
}

final class MemorySecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private let readError: (any Error)?
    private var deleteError: (any Error)?

    init(readError: (any Error)? = nil, deleteError: (any Error)? = nil) {
        self.readError = readError
        self.deleteError = deleteError
    }

    var isEmpty: Bool { lock.withLock { values.isEmpty } }
    func unlock() { lock.withLock { deleteError = nil } }

    func read(_ key: String) throws -> String? {
        try lock.withLock {
            if let readError { throw readError }
            return values[key]
        }
    }
    func write(_ value: String, for key: String) { lock.withLock { values[key] = value } }
    func delete(_ key: String) throws {
        try lock.withLock {
            if let deleteError { throw deleteError }
            values[key] = nil
        }
    }
}

final class MemoryMarker: SignedOutMarker, @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set(_ isSet: Bool) { lock.withLock { value = isSet } }
}

@Suite("Session and backend client")
struct BackendTests {
    static let configuration = BackendConfiguration(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

    static func token(_ access: String, refresh: String, expiresIn: Int = 3600, anonymous: Bool = true) -> String {
        """
        {"access_token":"\(access)","refresh_token":"\(refresh)","expires_in":\(expiresIn),\
        "user":{"id":"8F14E45F-CEEA-467F-A0E6-1D3D5C5D5B5B","email":"","is_anonymous":\(anonymous)}}
        """
    }

    func client(
        _ transport: FakeTransport, secrets: MemorySecrets = MemorySecrets(), signedOut: MemoryMarker = MemoryMarker()
    ) -> BackendClient {
        let auth = AuthService(configuration: Self.configuration, secrets: secrets, transport: transport, signedOut: signedOut)
        var client = BackendClient(configuration: Self.configuration, auth: auth, transport: transport)
        client.sleep = { _ in }
        return client
    }

    @Test("Nothing is sent before a session is asked for")
    func freeTierIsSilent() async throws {
        let transport = FakeTransport { _, _ in (200, "{}", [:]) }
        let client = client(transport)
        #expect(try await client.auth.identity() == nil)
        await #expect(throws: BackendError(.signedOut)) { try await client.extractCommitments(from: "hi") }
        #expect(await transport.requests.isEmpty)
    }

    @Test("Parallel purchases create one anonymous user")
    func anonymousSignUpOnce() async throws {
        let transport = FakeTransport(delay: .milliseconds(20)) { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let auth = client(transport).auth
        async let first = auth.ensureSession()
        async let second = auth.ensureSession()
        let identities = try await [first, second]
        #expect(identities[0] == identities[1])
        #expect(identities[0].kind == .anonymous)
        #expect(await transport.paths == ["/auth/v1/signup"])
        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "apikey") == "anon")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.httpBody == Data("{}".utf8))
    }

    @Test("Parallel calls with an expired token share one refresh")
    func singleFlightRefresh() async throws {
        let transport = FakeTransport(delay: .milliseconds(20)) { request, _ in
            switch request.url?.path {
            case "/auth/v1/signup": (200, Self.token("old", refresh: "r1", expiresIn: 0), [:])
            default: (200, Self.token("new", refresh: "r2"), [:])
            }
        }
        let auth = client(transport).auth
        try await auth.ensureSession()
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 { group.addTask { try await auth.accessToken() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(tokens == Array(repeating: "new", count: 5))
        #expect(await transport.paths == ["/auth/v1/signup", "/auth/v1/token?grant_type=refresh_token"])
    }

    @Test("Only a definite rejection signs out", arguments: [
        (400, true), (401, true), (429, false), (500, false), (503, false),
    ])
    func refreshRejection(status: Int, signsOut: Bool) async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup"
                ? (200, Self.token("old", refresh: "r1", expiresIn: 0), [:]) : (status, "{}", [:])
        }
        let auth = client(transport).auth
        try await auth.ensureSession()
        await #expect(throws: BackendError.self) { try await auth.accessToken() }
        let isSignedOut = try await auth.identity() == nil
        #expect(isSignedOut == signsOut)
    }

    @Test("Being offline keeps the session")
    func offlineKeepsSession() async throws {
        let transport = FakeTransport { request, _ in
            guard request.url?.path == "/auth/v1/signup" else { throw URLError(.notConnectedToInternet) }
            return (200, Self.token("old", refresh: "r1", expiresIn: 0), [:])
        }
        let auth = client(transport).auth
        try await auth.ensureSession()
        await #expect(throws: BackendError(.offline)) { try await auth.accessToken() }
        #expect(try await auth.identity() != nil)
    }

    @Test("A locked Keychain is an error, not a sign-out")
    func unreadableSecrets() async {
        struct Locked: Error {}
        let transport = FakeTransport { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let auth = client(transport, secrets: MemorySecrets(readError: Locked())).auth
        await #expect(throws: Locked.self) { try await auth.ensureSession() }
        #expect(await transport.requests.isEmpty)
    }

    @Test("The session survives a relaunch")
    func persistence() async throws {
        let secrets = MemorySecrets()
        let transport = FakeTransport { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let identity = try await client(transport, secrets: secrets).auth.ensureSession()
        #expect(try await client(transport, secrets: secrets).auth.identity() == identity)
        #expect(try await client(transport, secrets: secrets).auth.accessToken() == "a")
    }

    @Test("A session the Keychain can't delete is never used again")
    func signOutWithoutKeychain() async throws {
        let secrets = MemorySecrets(deleteError: CocoaError(.fileWriteNoPermission))
        let marker = MemoryMarker()
        let transport = FakeTransport { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let auth = client(transport, secrets: secrets, signedOut: marker).auth
        try await auth.ensureSession()
        #expect(await auth.signOut() != nil)
        #expect(try await auth.identity() == nil)
        #expect(!secrets.isEmpty)

        // The next launches: still locked, then deleted.
        #expect(try await client(transport, secrets: secrets, signedOut: marker).auth.identity() == nil)
        #expect(!secrets.isEmpty)
        secrets.unlock()
        #expect(try await client(transport, secrets: secrets, signedOut: marker).auth.identity() == nil)
        #expect(secrets.isEmpty)
        #expect(!marker.isSet)
    }

    @Test("Signing out works when the Keychain can't be read")
    func signOutUnreadable() async throws {
        let secrets = MemorySecrets(readError: CocoaError(.fileReadNoPermission))
        let auth = client(FakeTransport { _, _ in (500, "", [:]) }, secrets: secrets).auth
        await #expect(throws: CocoaError.self) { try await auth.identity() }
        #expect(await auth.signOut() == nil)
        #expect(try await auth.identity() == nil)
    }

    @Test("Signing in again ends the signed-out state")
    func signInAfterFailedDelete() async throws {
        let secrets = MemorySecrets(deleteError: CocoaError(.fileWriteNoPermission))
        let marker = MemoryMarker()
        let transport = FakeTransport { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let auth = client(transport, secrets: secrets, signedOut: marker).auth
        try await auth.ensureSession()
        await auth.signOut()
        let identity = try await auth.signIn(appleIDToken: "jwt", nonce: "raw", email: nil)
        #expect(try await client(transport, secrets: secrets, signedOut: marker).auth.identity() == identity)
    }

    @Test("Sign in with Apple replaces the anonymous user")
    func appleSignIn() async throws {
        let transport = FakeTransport { _, _ in (200, Self.token("a", refresh: "r"), [:]) }
        let auth = client(transport).auth
        try await auth.ensureSession()
        let identity = try await auth.signIn(appleIDToken: "jwt", nonce: "raw", email: "a@example.com")
        #expect(identity.kind == .apple)
        #expect(identity.email == "a@example.com")
        let body = try #require(await transport.requests.last?.httpBody)
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["provider": "apple", "id_token": "jwt", "nonce": "raw"])
        #expect(await transport.paths.last == "/auth/v1/token?grant_type=id_token")
        #expect(await auth.signOut() == nil)
        #expect(try await auth.identity() == nil)
    }

    @Test("Work for one user stops when another signs in")
    func staysWithItsUser() async throws {
        let transport = FakeTransport { request, count in
            guard request.url?.path.hasPrefix("/auth") == true else { return (200, "[]", [:]) }
            let user = count == 1 ? "aaaaaaaa-ceea-467f-a0e6-1d3d5c5d5b5b" : "bbbbbbbb-ceea-467f-a0e6-1d3d5c5d5b5b"
            return (200, """
            {"access_token":"t\(count)","refresh_token":"r\(count)","expires_in":3600,\
            "user":{"id":"\(user)","email":"","is_anonymous":false}}
            """, [:])
        }
        let client = client(transport)
        let first = try await client.auth.signIn(appleIDToken: "a", nonce: "n", email: nil)
        let bound = client.acting(as: first.userID)
        _ = try await bound.pull(EntityRecord.self, table: "entities", cursor: nil, offset: 0)

        _ = try await client.auth.signIn(appleIDToken: "b", nonce: "n", email: nil)
        await #expect(throws: BackendError(.signedOut)) {
            _ = try await bound.pull(EntityRecord.self, table: "entities", cursor: nil, offset: 0)
        }
        #expect(await transport.paths.filter { $0.hasPrefix("/rest") }.count == 1)
    }

    @Test("A 401 refreshes once and repeats the call")
    func refreshAfterUnauthorized() async throws {
        let transport = FakeTransport { request, _ in
            switch request.url?.path {
            case "/auth/v1/signup": (200, Self.token("old", refresh: "r1"), [:])
            case "/auth/v1/token": (200, Self.token("new", refresh: "r2"), [:])
            default:
                request.value(forHTTPHeaderField: "Authorization") == "Bearer new"
                    ? (200, #"{"commitments": [], "rejected": []}"#, [:]) : (401, #"{"error": "unauthorized"}"#, [:])
            }
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        #expect(try await client.extractCommitments(from: "hello").isEmpty)
        #expect(await transport.requests.count == 4)
        #expect(await transport.requests.last?.value(forHTTPHeaderField: "apikey") == "anon")
    }

    @Test("Failures are typed and retried only when that can help", arguments: [
        (403, "subscription_required", ServiceFailure.subscriptionRequired, 1),
        (400, "invalid_request", .invalidRequest, 1),
        (422, "model_output_invalid", .modelOutputInvalid, 1),
        (404, "not_found", .invalidRequest, 1),
        (405, "method_not_allowed", .invalidRequest, 1),
        (429, "rate_limited", .rateLimited, 3),
        (500, "internal", .serviceUnavailable, 3),
        (502, "ai_unavailable", .serviceUnavailable, 3),
        (503, "ai_unavailable", .serviceUnavailable, 3),
        (504, "internal", .serviceUnavailable, 3),
    ])
    func failures(status: Int, code: String, expected: ServiceFailure, calls: Int) async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup"
                ? (200, Self.token("a", refresh: "r"), [:]) : (status, "{\"error\": \"\(code)\"}", [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        do {
            _ = try await client.extractCommitments(from: "hello")
            Issue.record("Expected a failure")
        } catch let error as BackendError {
            #expect(error.failure == expected)
            #expect(error.status == status)
        }
        #expect(await transport.requests.count == calls + 1)
    }

    @Test("A dropped connection is tried again, no connection is not", arguments: [
        (URLError.Code.networkConnectionLost, 3, ServiceFailure.offline),
        (.notConnectedToInternet, 1, .offline),
        (.timedOut, 1, .serviceUnavailable),
    ])
    func networkErrors(code: URLError.Code, calls: Int, expected: ServiceFailure) async throws {
        let transport = FakeTransport { request, _ in
            guard request.url?.path == "/auth/v1/signup" else { throw URLError(code) }
            return (200, Self.token("a", refresh: "r"), [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        await #expect(throws: BackendError(expected)) { try await client.extractCommitments(from: "hello") }
        #expect(await transport.requests.count == calls + 1)
    }

    @Test("The extraction request names the screenshot's day and time zone")
    func extractionDates() async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup"
                ? (200, Self.token("a", refresh: "r"), [:]) : (200, #"{"commitments": [], "rejected": []}"#, [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        // 23:30 UTC on 1 March is already 2 March in Tokyo.
        let taken = try #require(ISO8601DateFormatter().date(from: "2026-03-01T23:30:00Z"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        _ = try await client.extractCommitments(from: "hello", capturedAt: taken, timeZone: tokyo)
        let body = try #require(await transport.requests.last?.httpBody)
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["text": "hello", "reference_date": "2026-03-02", "time_zone": "Asia/Tokyo"])
    }

    @Test("Account deletion needs the server's confirmation", arguments: [true, false])
    func deleteAccount(confirmed: Bool) async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup"
                ? (200, Self.token("a", refresh: "r"), [:]) : (200, "{\"deleted\": \(confirmed)}", [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        if confirmed {
            let response = try await client.deleteAccount(appleAuthorizationCode: "code")
            #expect(response.appleTokenRevoked == nil)
        } else {
            await #expect(throws: BackendError.self) { try await client.deleteAccount(appleAuthorizationCode: nil) }
        }
        #expect(await transport.requests.last?.httpMethod == "DELETE")
    }

    @Test("Push asks for merged rows back")
    func push() async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup" ? (200, Self.token("a", refresh: "r"), [:]) : (201, "[]", [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        let row = EntityRecord(id: UUID(), name: "Comcast", createdAt: .now, deletedAt: nil, updatedAt: nil)
        #expect(try await client.push([row], table: "entities").isEmpty)
        let request = try #require(await transport.requests.last)
        #expect(request.url?.absoluteString == "https://example.supabase.co/rest/v1/entities?on_conflict=id")
        #expect(request.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=representation")
    }

    private static func isSignUp(_ request: URLRequest) -> Bool { request.url?.path == "/auth/v1/signup" }

    private static let rows = ["Comcast", "Acme"].map {
        EntityRecord(id: UUID(), name: $0, createdAt: .now, deletedAt: nil, updatedAt: nil)
    }

    private static func fixtureText(_ file: String, _ path: String) throws -> String {
        let json = try JSONSerialization.data(withJSONObject: FixtureTests.json(file, path))
        return try #require(String(bytes: json, encoding: .utf8))
    }

    @Test("A taken id is replaced and the batch sent again")
    func takenID() async throws {
        var rows = Self.rows
        let id = "7f1c2a9e-3b54-4d1a-9c55-0a6f3c1d2e4b"
        rows[1].id = try #require(UUID(uuidString: id))
        let refusal = try Self.fixtureText("sync-id-taken", "body")
        let transport = FakeTransport { request, _ in
            if Self.isSignUp(request) { return (200, Self.token("a", refresh: "r"), [:]) }
            let body = String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            return body.contains(id) ? (409, refusal, [:]) : (201, body, [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        let result = try await client.upload(rows, table: "entities")

        let renewed = try #require(result.renewed[rows[1].id])
        #expect(result.renewed.count == 1)
        #expect(result.stored.map(\.id) == [rows[0].id, renewed])
        #expect(result.purged.isEmpty)
        #expect(await transport.requests.count == 3)
    }

    @Test("A conflict about a row that wasn't sent, or another conflict, is an error", arguments: ["id_taken", "other"])
    func unknownConflict(message: String) async throws {
        let body = #"{"message":"\#(message)","details":"\#(UUID())"}"#
        let transport = FakeTransport { request, _ in
            Self.isSignUp(request) ? (200, Self.token("a", refresh: "r"), [:]) : (409, body, [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        await #expect(throws: BackendError.self) { try await client.upload(Self.rows, table: "entities") }
        #expect(await transport.requests.count == 2)
    }

    @Test("A pushed row missing from the answer was purged")
    func purgedOnPush() async throws {
        let answer = String(bytes: try JSONEncoder().encode([Self.rows[0]]), encoding: .utf8) ?? ""
        let transport = FakeTransport { request, _ in
            Self.isSignUp(request) ? (200, Self.token("a", refresh: "r"), [:]) : (201, answer, [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        let result = try await client.upload(Self.rows, table: "entities")
        #expect(result.stored.map(\.id) == [Self.rows[0].id])
        #expect(result.purged == [Self.rows[1].id])
    }

    @Test("Purged ids")
    func purgedIDs() async throws {
        let answer = try Self.fixtureText("sync-purged-ids", "response")
        let transport = FakeTransport { request, _ in
            Self.isSignUp(request) ? (200, Self.token("a", refresh: "r"), [:]) : (200, answer, [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        let cursor = SyncRules.Cursor(updatedAt: try #require(WireDate.date("2026-12-22T10:00:00Z")))
        let ids = try await client.purgedIDs(after: cursor, offset: 0)

        #expect(ids.map(\.kind) == ["commitments"])
        #expect(ids.first?.id == UUID(uuidString: "0c9d7e52-88a1-4f0e-b1a7-5d2e9f7a6b13"))
        let query = try #require(await transport.requests.last?.url?.query)
        let expected = try #require(FixtureTests.json("sync-purged-ids", "query") as? String)
        #expect(query.replacingOccurrences(of: ".000Z", with: "Z") == expected)
        #expect(SyncRules.purgedQuery(cursor: nil, offset: 0).allSatisfy { $0.name != "deleted_at" })
    }

    @Test("Deletions are a PATCH by id, apart from uploads")
    func deletions() async throws {
        let transport = FakeTransport { request, _ in
            request.url?.path == "/auth/v1/signup" ? (200, Self.token("a", refresh: "r"), [:]) : (204, "", [:])
        }
        let client = client(transport)
        try await client.auth.ensureSession()
        let ids = [UUID(), UUID()]
        try await client.delete(ids, table: "commitments", at: Date(timeIntervalSince1970: 1_774_432_800))

        let request = try #require(await transport.requests.last)
        #expect(request.httpMethod == "PATCH")
        let query = URLComponents(string: request.url?.absoluteString ?? "")?.queryItems
        let expected = "in.(" + ids.map { $0.uuidString.lowercased() }.joined(separator: ",") + ")"
        #expect(query == [URLQueryItem(name: "id", value: expected)])
        let body = try JSONDecoder().decode([String: String].self, from: try #require(request.httpBody))
        #expect(body == ["deleted_at": "2026-03-25T10:00:00.000Z"])

        let sent = await transport.requests.count
        try await client.delete([], table: "commitments", at: .now)
        #expect(await transport.requests.count == sent)
    }
}
