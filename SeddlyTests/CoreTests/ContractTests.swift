import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

/// Bodies here are the ones in docs/BACKEND_CONTRACT.md with its placeholders
/// filled in. Change both together.
@Suite("Backend contract")
struct ContractTests {
    private func object(_ value: some Encodable) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test("verify-purchase request")
    func verifyRequest() throws {
        let body = try object(VerifyPurchaseRequest(signedTransaction: "jws"))
        #expect(body as? [String: String] == ["platform": "apple", "signed_transaction": "jws"])
    }

    @Test("verify-purchase response", arguments: [
        (#"{"tier": "pro", "status": "active", "expires_at": "2026-04-01T00:00:00Z"}"#, SubscriptionTier.pro),
        (#"{"tier": "pro_plus", "status": "grace_period", "expires_at": "2026-04-01T00:00:00Z"}"#, .proPlus),
        (#"{"tier": "pro", "status": "expired", "expires_at": "2026-01-01T00:00:00Z"}"#, .free),
        (#"{"tier": "pro_plus", "status": "revoked", "expires_at": null}"#, .free),
        (#"{"tier": "free", "status": "active", "expires_at": null}"#, .free),
    ])
    func verifyResponse(_ json: String, _ expected: SubscriptionTier) throws {
        let decoded = try JSONDecoder().decode(VerifyPurchaseResponse.self, from: Data(json.utf8))
        #expect(decoded.effectiveTier == expected)
    }

    @Test("An unknown tier is an error, not free")
    func unknownTier() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                VerifyPurchaseResponse.self,
                from: Data(#"{"tier": "gold", "status": "active", "expires_at": null}"#.utf8)
            )
        }
    }

    @Test("extract-commitments")
    func extraction() throws {
        #expect(try object(ExtractionRequest(text: "hi")) as? [String: String] == ["text": "hi"])
        let json = """
        {"commitments": [{"text": "I'll refund you by Friday", "made_by": "Acme", "type": "firm_promise",
                          "deadline": "2026-03-13", "dollar_amount": 19.99, "confidence": 9, "reasoning": "Explicit"},
                         {"text": "Will call", "made_by": "Unknown", "type": "soft_commitment", "deadline": null,
                          "dollar_amount": null, "confidence": 4, "reasoning": "Vague"}],
         "rejected": [{"text": "hello", "type": "irrelevant", "confidence": 1, "reasoning": "Greeting"}]}
        """
        let decoded = try JSONDecoder().decode(ExtractionResponse.self, from: Data(json.utf8))
        #expect(decoded.commitments.count == 2)
        let first = decoded.commitments[0]
        #expect(first.counterparty == "Acme")
        #expect(first.commitmentType == .firmPromise)
        #expect(first.amount == Decimal(string: "19.99"))
        #expect(Clock.ymd(first.deadline.flatMap { WireDate.day($0, calendar: Clock.calendar) }) == "2026-03-13")
        #expect(decoded.commitments[1].counterparty == nil)
        #expect(decoded.commitments[1].deadline == nil)
        #expect(decoded.commitments[1].amount == nil)
    }

    @Test("A body without commitments is a failure, not an empty result")
    func malformedExtraction() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ExtractionResponse.self, from: Data(#"{"error": "ai_unavailable"}"#.utf8))
        }
    }

    @Test("Other bodies")
    func others() throws {
        let summary = try JSONDecoder().decode(DisputeSummaryResponse.self, from: Data(#"{"summary": "Timeline"}"#.utf8))
        #expect(summary.summary == "Timeline")
        let deleted = try JSONDecoder().decode(DeleteAccountResponse.self, from: Data(#"{"deleted": true}"#.utf8))
        #expect(deleted.deleted)
        #expect(try object(RegisterDeviceRequest(token: "abc")) as? [String: String] == ["p_token": "abc", "p_platform": "ios"])
        let auth = try JSONDecoder().decode(AuthTokenResponse.self, from: Data("""
        {"access_token": "a", "token_type": "bearer", "expires_in": 3600, "refresh_token": "r",
         "user": {"id": "5f0c", "email": "", "is_anonymous": true}}
        """.utf8))
        #expect(auth.user.isAnonymous == true)
        #expect(auth.expiresIn == 3600)
    }

    @Test("Error codes map to a stored reason", arguments: [
        ("unauthorized", 401, ServiceFailure.signedOut), ("subscription_required", 403, .subscriptionRequired),
        ("invalid_request", 400, .invalidRequest), ("rate_limited", 429, .rateLimited),
        ("ai_unavailable", 502, .serviceUnavailable), ("internal", 500, .serviceUnavailable),
    ])
    func errors(_ code: String, _ status: Int, _ expected: ServiceFailure) {
        let parsed = APIErrorCode(body: Data("{\"error\": \"\(code)\"}".utf8))
        #expect(parsed?.rawValue == code)
        #expect(RetryPolicy.failure(status: status, code: parsed) == expected)
        #expect(RetryPolicy.failure(status: status, code: nil) == expected)
    }
}

@Suite("Retry policy")
struct RetryPolicyTests {
    @Test("Waits as the server asks, within reason")
    func retryAfter() {
        #expect(RetryPolicy.delay(afterAttempt: 1, failure: .rateLimited, retryAfter: 7) == 7)
        #expect(RetryPolicy.delay(afterAttempt: 1, failure: .rateLimited, retryAfter: 60) == nil)
        #expect(RetryPolicy.delay(afterAttempt: 1, failure: .serviceUnavailable, retryAfter: nil) == 1)
        #expect(RetryPolicy.delay(afterAttempt: 2, failure: .serviceUnavailable, retryAfter: nil) == 2)
        #expect(RetryPolicy.delay(afterAttempt: 3, failure: .serviceUnavailable, retryAfter: nil) == nil)
        #expect(RetryPolicy.delay(afterAttempt: 1, failure: .subscriptionRequired, retryAfter: nil) == nil)
        #expect(RetryPolicy.retryAfter(header: " 12 ") == 12)
        #expect(RetryPolicy.retryAfter(header: "soon") == nil)
    }

    @Test("Queue items back off, then wait for the user")
    func queueBackoff() {
        let now = Clock.reference
        #expect(RetryPolicy.nextRun(afterRuns: 1, failure: .offline, now: now) == now)
        #expect(RetryPolicy.nextRun(afterRuns: 3, failure: .serviceUnavailable, now: now) == now.addingTimeInterval(120))
        #expect(RetryPolicy.nextRun(afterRuns: 1, failure: .rateLimited, now: now, retryAfter: 90) == now.addingTimeInterval(90))
        #expect(RetryPolicy.nextRun(afterRuns: 1, failure: .subscriptionRequired, now: now) == nil)
        #expect(RetryPolicy.nextRun(afterRuns: RetryPolicy.maxAutomaticRuns, failure: .offline, now: now) == nil)
    }

    @Test("Every failure tells the user what to do", arguments: ServiceFailure.allCases)
    func messages(_ failure: ServiceFailure) {
        #expect(!failure.title.isEmpty)
        #expect(!failure.nextStep.isEmpty)
    }

    @Test("Being offline is not being signed out")
    func offline() {
        #expect(RetryPolicy.failure(urlErrorCode: .notConnectedToInternet) == .offline)
        #expect(RetryPolicy.failure(urlErrorCode: .networkConnectionLost) == .offline)
        #expect(RetryPolicy.failure(urlErrorCode: .cancelled) == .cancelled)
    }
}

@Suite("Timeouts")
struct TimeoutTests {
    @Test("A slow answer counts as an attempt and waits, so it can't repeat for ever")
    func countsAsAttempt() throws {
        let failure = RetryPolicy.failure(urlErrorCode: .timedOut)
        #expect(failure == .serviceUnavailable)
        let next = try #require(RetryPolicy.nextRun(afterRuns: 1, failure: failure, now: Clock.reference))
        #expect(next > Clock.reference)
        #expect(RetryPolicy.nextRun(afterRuns: RetryPolicy.maxAutomaticRuns, failure: failure, now: Clock.reference) == nil)
    }

    @Test("The session doesn't cut the longest request short")
    func sessionAllowsLongRequests() {
        // The dispute summary waits 130 seconds.
        #expect(URLSessionTransport.configuration().timeoutIntervalForRequest > 130)
    }
}

@Suite("Entitlements")
struct EntitlementRulesTests {
    private let now = Clock.reference
    private typealias Product = AppConstants.SubscriptionProductID

    @Test("Exact product ids decide the tier")
    func products() {
        #expect(EntitlementRules.tier(forProductID: Product.proMonthly) == .pro)
        #expect(EntitlementRules.tier(forProductID: Product.proPlusYearly) == .proPlus)
        #expect(EntitlementRules.tier(forProductID: "com.example.pro.other") == .free)
    }

    @Test("Highest active entitlement wins; expired and revoked do not count")
    func resolution() {
        let future = now.addingTimeInterval(1_000)
        let past = now.addingTimeInterval(-1_000)
        let pro = EntitlementRecord(productID: Product.proMonthly, expiresAt: future)
        let plusExpired = EntitlementRecord(productID: Product.proPlusMonthly, expiresAt: past)
        let plusGrace = EntitlementRecord(productID: Product.proPlusMonthly, expiresAt: past, isInGracePeriod: true)
        let plusRevoked = EntitlementRecord(productID: Product.proPlusYearly, expiresAt: future, revokedAt: past)
        #expect(EntitlementRules.tier(from: [], now: now) == .free)
        #expect(EntitlementRules.tier(from: [pro, plusExpired, plusRevoked], now: now) == .pro)
        #expect(EntitlementRules.tier(from: [pro, plusGrace], now: now) == .proPlus)
        #expect(EntitlementRules.best([pro, plusGrace], now: now) == plusGrace)
    }

    @Test("A lapse while the app was closed is noticed")
    func changes() {
        #expect(EntitlementRules.change(from: .proPlus, to: .free) == .downgraded(from: .proPlus, to: .free))
        #expect(EntitlementRules.change(from: .free, to: .pro) == .upgraded(from: .free, to: .pro))
        #expect(EntitlementRules.change(from: nil, to: .pro) == .none)
        #expect(EntitlementRules.change(from: .pro, to: .pro) == .none)
    }
}

@Suite("Extension manifests")
struct ExtensionManifestTests {
    /// Anywhere else iOS ignores the rule. The extension is then offered for
    /// everything, and App Review rejects it.
    @Test("The share sheet rule sits inside NSExtensionAttributes")
    func shareRule() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("SeddlyShareExtension/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let manifest = try #require(plist?["NSExtension"] as? [String: Any])
        let attributes = try #require(manifest["NSExtensionAttributes"] as? [String: Any])
        let rule = try #require(attributes["NSExtensionActivationRule"] as? [String: Any])
        #expect(rule["NSExtensionActivationSupportsImageWithMaxCount"] as? Int == 10)
        #expect(manifest["NSExtensionActivationRule"] == nil)
    }
}
