import Foundation

// Request and response bodies from docs/BACKEND_CONTRACT.md. Property names use
// the wire spelling through CodingKeys so no key-conversion strategy is needed.

struct ExtractionRequest: Codable, Equatable, Sendable {
    var text: String
}

struct ExtractedCommitment: Codable, Equatable, Sendable {
    var text: String
    var madeBy: String?
    var type: String?
    var category: String?
    var deadline: String?
    var dollarAmount: Decimal?
    var confidence: Int
    var reasoning: String?

    enum CodingKeys: String, CodingKey {
        case text, type, category, deadline, confidence, reasoning
        case madeBy = "made_by"
        case dollarAmount = "dollar_amount"
    }

    var commitmentType: CommitmentType? { type.flatMap(CommitmentType.init(rawValue:)) }
    var commitmentCategory: CommitmentCategory? { category.flatMap(CommitmentCategory.init(rawValue:)) }
    var clampedConfidence: Int { max(0, min(10, confidence)) }

    /// The model's placeholder names are treated as "no name".
    var counterparty: String? {
        guard let name = madeBy?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return ["unknown", "user", "n/a", "none", "null"].contains(name.lowercased()) ? nil : name
    }

    var amount: Decimal? {
        guard let dollarAmount, dollarAmount > 0, dollarAmount <= MoneyParser.maximum else { return nil }
        return MoneyParser.roundedToCents(dollarAmount)
    }
}

struct ExtractionResponse: Decodable, Equatable, Sendable {
    /// `rejected` is ignored on purpose: the app never shows it.
    var commitments: [ExtractedCommitment]
}

/// `generate-dispute-summary` request, within the limits its validator enforces.
struct DisputeSummaryRequest: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var summary: String
        var screenshotDate: String
        var deadline: String?
        var dollarAmount: Decimal?
        var status: String
        var source: String

        enum CodingKeys: String, CodingKey {
            case summary, deadline, status, source
            case screenshotDate = "screenshot_date"
            case dollarAmount = "dollar_amount"
        }

        init(
            summary: String, madeOn: Date, deadline: Date?, dollarAmount: Decimal?,
            status: CommitmentStatus, source: CommitmentSource
        ) {
            self.summary = String(summary.prefix(500))
            screenshotDate = WireDate.string(madeOn)
            self.deadline = deadline.map(WireDate.string)
            self.dollarAmount = dollarAmount
            self.status = status.rawValue
            self.source = source.wireValue
        }
    }

    static let maxItems = 100

    var entityName: String
    var commitments: [Item]

    enum CodingKeys: String, CodingKey {
        case entityName = "entity_name"
        case commitments
    }
}

struct DisputeSummaryResponse: Codable, Equatable, Sendable {
    var summary: String
}

struct VerifyPurchaseRequest: Codable, Equatable, Sendable {
    var platform = "apple"
    var signedTransaction: String

    enum CodingKeys: String, CodingKey {
        case platform
        case signedTransaction = "signed_transaction"
    }
}

struct VerifyPurchaseResponse: Decodable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case active
        case gracePeriod = "grace_period"
        case expired
        case revoked
    }

    var tier: SubscriptionTier
    var status: Status
    var expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case tier, status
        case expiresAt = "expires_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTier = try container.decode(String.self, forKey: .tier)
        guard let tier = SubscriptionTier(wireValue: rawTier) else {
            throw DecodingError.dataCorruptedError(forKey: .tier, in: container, debugDescription: "Unknown tier")
        }
        self.tier = tier
        status = try container.decode(Status.self, forKey: .status)
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt).flatMap(WireDate.date)
    }

    /// Tier the server will honour for this user right now.
    var effectiveTier: SubscriptionTier {
        switch status {
        case .active, .gracePeriod: tier
        case .expired, .revoked: .free
        }
    }
}

struct RegisterDeviceRequest: Codable, Equatable, Sendable {
    var token: String
    var platform = "ios"

    enum CodingKeys: String, CodingKey {
        case token = "p_token"
        case platform = "p_platform"
    }
}

struct DeleteAccountRequest: Codable, Equatable, Sendable {
    /// Fresh code from Sign in with Apple, so the server can revoke its token.
    var appleAuthorizationCode: String

    enum CodingKeys: String, CodingKey {
        case appleAuthorizationCode = "apple_authorization_code"
    }
}

struct DeleteAccountResponse: Codable, Equatable, Sendable {
    var deleted: Bool
    /// Nil if the account never used Sign in with Apple.
    var appleTokenRevoked: Bool?

    enum CodingKeys: String, CodingKey {
        case deleted
        case appleTokenRevoked = "apple_token_revoked"
    }
}

struct AuthTokenResponse: Decodable, Equatable, Sendable {
    struct User: Decodable, Equatable, Sendable {
        var id: String
        var email: String?
        var isAnonymous: Bool?

        enum CodingKeys: String, CodingKey {
            case id, email
            case isAnonymous = "is_anonymous"
        }
    }

    var accessToken: String
    var refreshToken: String
    var expiresIn: Double
    var user: User

    enum CodingKeys: String, CodingKey {
        case user
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

/// Error codes every edge function returns as `{"error": "<code>"}`.
/// 409 from the tables: the id of an uploaded row belongs to another account.
struct TakenID: Decodable {
    let id: UUID

    private enum CodingKeys: String, CodingKey { case message, details }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(String.self, forKey: .message) == "id_taken" else {
            throw DecodingError.dataCorruptedError(forKey: .message, in: c, debugDescription: "A different conflict")
        }
        id = try c.decode(UUID.self, forKey: .details)
    }
}

enum APIErrorCode: String, Codable, Sendable, CaseIterable {
    case unauthorized
    case subscriptionRequired = "subscription_required"
    case invalidRequest = "invalid_request"
    case rateLimited = "rate_limited"
    case aiUnavailable = "ai_unavailable"
    case notFound = "not_found"
    case methodNotAllowed = "method_not_allowed"
    case `internal`

    private struct Body: Decodable { var error: String }

    init?(body: Data) {
        guard let decoded = try? JSONDecoder().decode(Body.self, from: body) else { return nil }
        self.init(rawValue: decoded.error)
    }
}
