import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where secrets are kept. The app uses the Keychain.
protocol SecretStore: Sendable {
    /// Nil when nothing is stored. Throws when the value exists but cannot be
    /// read right now, so callers never mistake a locked device for "signed out".
    func read(_ key: String) throws -> String?
    func write(_ value: String, for key: String) throws
    func delete(_ key: String) throws
}

/// Remembers a sign-out outside the Keychain, for when a leftover session can't
/// be deleted there.
protocol SignedOutMarker: Sendable {
    var isSet: Bool { get }
    func set(_ isSet: Bool)
}

struct DefaultsSignedOutMarker: SignedOutMarker {
    private static let key = "isSignedOut"

    var isSet: Bool { UserDefaults.standard.bool(forKey: Self.key) }
    func set(_ isSet: Bool) { UserDefaults.standard.set(isSet, forKey: Self.key) }
}

struct AuthIdentity: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Created silently for Pro. Enough for AI, tied to this install.
        case anonymous
        /// Sign in with Apple. Needed for sync between devices.
        case apple
    }

    var userID: String
    var kind: Kind
    var email: String?
}

/// Holds the Supabase session.
///
/// Free users never have one: nothing here touches the network until a purchase
/// or a sign-in asks for a session.
actor AuthService {
    private struct Session: Codable, Equatable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var identity: AuthIdentity
    }

    private static let sessionKey = "session"
    /// Refresh this long before the token expires.
    private static let expiryMargin: TimeInterval = 60

    private let configuration: BackendConfiguration?
    private let secrets: any SecretStore
    private let transport: any HTTPTransport
    private let signedOut: any SignedOutMarker

    private var session: Session?
    private var isLoaded = false
    private var refreshTask: Task<Session, any Error>?
    private var anonymousTask: Task<Session, any Error>?

    init(
        configuration: BackendConfiguration?,
        secrets: any SecretStore,
        transport: any HTTPTransport = URLSessionTransport(),
        signedOut: any SignedOutMarker = DefaultsSignedOutMarker()
    ) {
        self.configuration = configuration
        self.secrets = secrets
        self.transport = transport
        self.signedOut = signedOut
    }

    // MARK: - State

    func identity() throws -> AuthIdentity? {
        try load()
        return session?.identity
    }

    // MARK: - Tokens

    /// A token that is valid now, refreshed if needed.
    ///
    /// Throws `.signedOut` only if there is no session or the server rejected
    /// the refresh token. Network trouble throws `.offline` and keeps the session.
    ///
    /// - Parameter userID: the only user this call may be made as. Throws
    ///   `.signedOut` when it is no longer them.
    func accessToken(for userID: String? = nil) async throws -> String {
        let session = try session(of: userID)
        guard Date.now >= session.expiresAt.addingTimeInterval(-Self.expiryMargin) else { return session.accessToken }
        return try await refresh().accessToken
    }

    /// Call after a 401. Returns the current token if another caller already
    /// replaced the rejected one.
    func accessToken(replacing rejected: String, for userID: String? = nil) async throws -> String {
        let session = try session(of: userID)
        guard session.accessToken == rejected else { return try await accessToken(for: userID) }
        return try await refresh().accessToken
    }

    private func session(of userID: String?) throws -> Session {
        try load()
        guard let session, userID == nil || session.identity.userID == userID else { throw BackendError(.signedOut) }
        return session
    }

    /// Every caller waits for the same request: refresh tokens are single use,
    /// so a second parallel refresh would be rejected and end the session.
    private func refresh() async throws -> Session {
        if let refreshTask { return try await refreshTask.value }
        guard let used = session else { throw BackendError(.signedOut) }

        let task = Task { try await self.performRefresh(used) }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh(_ used: Session) async throws -> Session {
        do {
            let response = try await post(
                "auth/v1/token",
                query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                body: ["refresh_token": used.refreshToken]
            )
            // Signed out or switched account while waiting: drop the answer.
            guard session?.refreshToken == used.refreshToken else { throw BackendError(.signedOut) }
            return try store(response, kind: used.identity.kind, email: used.identity.email)
        } catch let error as BackendError where error.status == 400 || error.status == 401 {
            if session?.refreshToken == used.refreshToken { clear() }
            throw BackendError(.signedOut, status: error.status)
        }
    }

    // MARK: - Identity

    /// Makes sure there is a session, creating an anonymous user if necessary.
    @discardableResult
    func ensureSession() async throws -> AuthIdentity {
        try load()
        if let session { return session.identity }
        if let anonymousTask { return try await anonymousTask.value.identity }

        let task = Task { try await self.performAnonymousSignUp() }
        anonymousTask = task
        defer { anonymousTask = nil }
        return try await task.value.identity
    }

    private func performAnonymousSignUp() async throws -> Session {
        let response = try await post("auth/v1/signup", query: [], body: [:])
        // Signing in with Apple meanwhile takes precedence.
        if let session { return session }
        return try store(response, kind: .anonymous, email: nil)
    }

    func signIn(appleIDToken: String, nonce: String, email: String?) async throws -> AuthIdentity {
        try load()
        let response = try await post(
            "auth/v1/token",
            query: [URLQueryItem(name: "grant_type", value: "id_token")],
            body: ["provider": "apple", "id_token": appleIDToken, "nonce": nonce]
        )
        let known = response.user.email.flatMap { $0.isEmpty ? nil : $0 }
        return try store(response, kind: .apple, email: known ?? email).identity
    }

    /// Always ends the session. Returns the error if the Keychain kept its copy,
    /// which is never used again and is deleted at the next launch.
    @discardableResult
    func signOut() -> (any Error)? { clear() }

    // MARK: - Storage

    private func load() throws {
        guard !isLoaded else { return }
        if signedOut.isSet {
            clear()
            return
        }
        if let text = try secrets.read(Self.sessionKey) {
            session = try? JSONDecoder().decode(Session.self, from: Data(text.utf8))
        }
        isLoaded = true
    }

    private func store(_ response: AuthTokenResponse, kind: AuthIdentity.Kind, email: String?) throws -> Session {
        let new = Session(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: Date.now.addingTimeInterval(response.expiresIn),
            identity: AuthIdentity(userID: response.user.id.lowercased(), kind: kind, email: email)
        )
        // In memory first: the old refresh token is already spent, so the new
        // one has to be used even if the Keychain write fails.
        session = new
        guard let text = String(data: try JSONEncoder().encode(new), encoding: .utf8) else {
            throw BackendError(.badResponse)
        }
        try secrets.write(text, for: Self.sessionKey)
        // Only now does the Keychain hold a session that may be used.
        signedOut.set(false)
        return new
    }

    @discardableResult
    private func clear() -> (any Error)? {
        session = nil
        isLoaded = true
        signedOut.set(true)
        do {
            try secrets.delete(Self.sessionKey)
            signedOut.set(false)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Requests

    private func post(_ path: String, query: [URLQueryItem], body: [String: String]) async throws -> AuthTokenResponse {
        guard let configuration else { throw BackendError(.notConfigured) }
        var components = URLComponents(
            url: configuration.url.appendingPathComponent(path), resolvingAgainstBaseURL: false
        )
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw BackendError(.notConfigured) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // No user JWT exists yet, and the anon key is never a Bearer token.
        request.setValue(configuration.anonKey, forHTTPHeaderField: "apikey")
        request.httpBody = try JSONEncoder().encode(body)

        do {
            let (data, response) = try await transport.send(request)
            guard (200..<300).contains(response.statusCode) else {
                throw BackendError(
                    RetryPolicy.failure(status: response.statusCode, code: nil),
                    retryAfter: RetryPolicy.retryAfter(header: response.value(forHTTPHeaderField: "Retry-After")),
                    status: response.statusCode
                )
            }
            return try JSONDecoder().decode(AuthTokenResponse.self, from: data)
        } catch {
            throw BackendError(wrapping: error)
        }
    }
}
