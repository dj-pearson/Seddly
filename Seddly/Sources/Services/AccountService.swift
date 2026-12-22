import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import UIKit

/// Who the user is to the backend, and whether the server knows what they paid
/// for. Free users have no identity and this class stays idle for them.
@MainActor
@Observable
final class AccountService {
    enum Verification: Equatable {
        case idle
        case verifying
        case verified(SubscriptionTier)
        case failed(ServiceFailure)
    }

    private(set) var identity: AuthIdentity?
    private(set) var verification: Verification = .idle

    let client: BackendClient

    /// The purchase granting the current tier as a StoreKit JWS. Set by
    /// `AppServices`, which connects this to `SubscriptionService`.
    @ObservationIgnored var currentPurchase: @MainActor () async -> String? = { nil }
    /// Called when a different user is signed in, or none.
    @ObservationIgnored var identityDidChange: @MainActor () -> Void = {}

    @ObservationIgnored private var presenting: (purchase: String, task: Task<SubscriptionTier, any Error>)?
    @ObservationIgnored private var appleNonce: String?
    @ObservationIgnored private let defaults: UserDefaults

    private static let presentedKey = "presentedPurchase"
    private static let deviceKey = "registeredDevice"

    /// Sync needs an identity that survives a new phone.
    var isSignedInForSync: Bool { identity?.kind == .apple }

    init(client: BackendClient, defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
    }

    /// Reads the stored identity. No network.
    func load() async {
        do {
            try await reload()
        } catch {
            AppLogger.auth.error("Stored session not readable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Throws when the Keychain can't be read, which doesn't mean that there is
    /// no account.
    func reload() async throws { update(try await client.auth.identity()) }

    private func update(_ new: AuthIdentity?) {
        guard new != identity else { return }
        let isOtherUser = new?.userID != identity?.userID
        identity = new
        if isOtherUser {
            verification = .idle
            identityDidChange()
        }
    }

    // MARK: - Purchases

    /// Shows the current purchase to the server, creating an anonymous user if
    /// there is none. Safe to repeat; the server keeps one owner per purchase.
    ///
    /// - Parameter isNewIdentity: waits for a request made as the previous user
    ///   instead of taking its answer.
    @discardableResult
    func presentCurrentPurchase(isNewIdentity: Bool = false) async throws -> SubscriptionTier {
        guard let purchase = await currentPurchase() else { throw BackendError(.subscriptionRequired) }
        if isNewIdentity, let running = presenting {
            _ = try? await running.task.value
            presenting = nil
        }
        if let presenting, presenting.purchase == purchase { return try await presenting.task.value }

        let task = Task { try await self.present(purchase) }
        presenting = (purchase, task)
        defer { if presenting?.purchase == purchase { presenting = nil } }
        return try await task.value
    }

    private func present(_ purchase: String) async throws -> SubscriptionTier {
        verification = .verifying
        do {
            update(try await client.auth.ensureSession())
            verification = .verifying
            let tier = try await client.verifyPurchase(signedTransaction: purchase).effectiveTier
            verification = .verified(tier)
            defaults.set(fingerprint(purchase), forKey: Self.presentedKey)
            return tier
        } catch {
            let failure = BackendError(wrapping: error)
            verification = .failed(failure.failure)
            AppLogger.auth.error("Purchase not verified: \(failure.failure.rawValue, privacy: .public)")
            await load()
            throw failure
        }
    }

    /// Presents the purchase unless the server already accepted this exact one
    /// for this user. Runs on every launch, so an offline purchase catches up.
    func presentPurchaseIfNeeded() async {
        guard let purchase = await currentPurchase() else { return }
        if identity != nil, defaults.string(forKey: Self.presentedKey) == fingerprint(purchase) { return }
        _ = try? await presentCurrentPurchase()
    }

    /// Digest, because the JWS itself does not belong in a preferences file.
    private func fingerprint(_ purchase: String) -> String {
        Self.sha256((identity?.userID ?? "") + "|" + purchase)
    }

    /// Runs a paid call. If the server does not know the user or the purchase,
    /// presents the purchase once and tries again.
    func withEntitlement<T: Sendable>(
        _ call: @Sendable (BackendClient) async throws -> T
    ) async throws -> T {
        do {
            return try await call(client)
        } catch let error as BackendError where error.failure == .signedOut || error.failure == .subscriptionRequired {
            await load()
            try await presentCurrentPurchase()
            return try await call(client)
        }
    }

    // MARK: - Sign in with Apple

    /// Configures the request of a `SignInWithAppleButton`.
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = UUID().uuidString + UUID().uuidString
        appleNonce = nonce
        request.requestedScopes = [.email]
        // Apple signs the hash; Supabase compares it with the original.
        request.nonce = Self.sha256(nonce)
    }

    /// Returns a message to show, or nil on success and when the user cancelled.
    func finishAppleSignIn(_ result: Result<ASAuthorization, any Error>) async -> String? {
        switch result {
        case .failure(let error):
            if let error = error as? ASAuthorizationError, error.code == .canceled { return nil }
            return String(localized: "Sign in with Apple didn't finish: \(error.localizedDescription)")
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }), let nonce = appleNonce else {
                return String(localized: "Apple didn't return an identity. Try again.")
            }
            appleNonce = nil
            do {
                update(try await client.auth.signIn(
                    appleIDToken: token, nonce: nonce, email: credential.email
                ))
            } catch {
                return BackendError(wrapping: error).errorDescription
            }
            // The purchase belonged to the anonymous user until now. If this
            // fails, `verification` shows it and the next launch repeats it.
            _ = try? await presentCurrentPurchase(isNewIdentity: true)
            return nil
        }
    }

    func signOut() async {
        if let error = await client.auth.signOut() {
            AppLogger.auth.error("Session not deleted, next launch tries again: \(error.localizedDescription, privacy: .public)")
        }
        defaults.removeObject(forKey: Self.presentedKey)
        defaults.removeObject(forKey: Self.deviceKey)
        await load()
    }

    /// Deletes everything on the server, then forgets the user here. Throws
    /// without changing anything if the server could not confirm.
    ///
    /// Apple requires its token to be revoked too, which needs a fresh code, so
    /// people who used Sign in with Apple confirm with Apple first. Returns a
    /// note to show if the revocation didn't work, else nil.
    func deleteAccount() async throws -> String? {
        var code: String?
        if isSignedInForSync {
            code = try await AppleReauthorization().authorizationCode()
        }
        let response = try await client.deleteAccount(appleAuthorizationCode: code)
        await signOut()
        guard response.appleTokenRevoked == false else { return nil }
        return String(
            localized: "Your account and data are deleted. To also remove Seddly from your Apple ID, open Settings, tap your name, then Sign in with Apple."
        )
    }

    /// Bearer token for the Pro+ API screen.
    func apiToken() async throws -> String { try await client.auth.accessToken() }

    // MARK: - Push

    func registerDevice(token: Data) async {
        guard let identity, isSignedInForSync else { return }
        let hex = token.map { String(format: "%02x", $0) }.joined()
        let registration = "\(identity.userID)|\(hex)"
        guard defaults.string(forKey: Self.deviceKey) != registration else { return }
        do {
            try await client.registerDevice(token: hex)
            defaults.set(registration, forKey: Self.deviceKey)
        } catch {
            // Sync still runs whenever the app opens; the next launch retries.
            AppLogger.sync.error("Push registration: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Asks for a fresh authorization code from Sign in with Apple.
@MainActor
private final class AppleReauthorization: NSObject {
    private var continuation: CheckedContinuation<String, any Error>?
    /// The controller keeps its delegate weakly and must outlive the request.
    private var controller: ASAuthorizationController?

    func authorizationCode() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [
                ASAuthorizationAppleIDProvider().createRequest(),
            ])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<String, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
    }
}

extension AppleReauthorization: @preconcurrency ASAuthorizationControllerDelegate {
    func authorizationController(
        controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) else {
            finish(.failure(BackendError(.badResponse)))
            return
        }
        finish(.success(code))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        let isCancelled = (error as? ASAuthorizationError)?.code == .canceled
        finish(.failure(isCancelled ? CancellationError() : error))
    }
}

extension AppleReauthorization: @preconcurrency ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first ?? ASPresentationAnchor()
    }
}
