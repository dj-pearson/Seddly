import Foundation
import Testing
#if canImport(SeddlyCore)
@testable import SeddlyCore
#else
@testable import Seddly
#endif

/// Checks the DTOs against the files the server's own tests use, so the two
/// sides can't drift apart.
@Suite("Backend fixtures")
struct FixtureTests {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("supabase/functions/_shared/fixtures")

    /// The JSON at `path` inside a fixture file.
    static func json(_ file: String, _ path: String...) throws -> Any {
        var value = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(file + ".json")))
        for key in path { value = try #require((value as? [String: Any])?[key]) }
        return value
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
    }

    static func encoded(_ value: some Encodable) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a = a as? [String: Any], let b = b as? [String: Any] else { return false }
        return NSDictionary(dictionary: a).isEqual(to: b)
    }

    @Test("Extraction")
    func extraction() throws {
        let request = try Self.json("extract-commitments", "request")
        #expect(Self.same(try Self.encoded(Self.decode(ExtractionRequest.self, request)), request))
        let dated = try Self.json("extract-commitments", "request_with_dates")
        let decoded = try Self.decode(ExtractionRequest.self, dated)
        #expect(Self.same(try Self.encoded(decoded), dated))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // 18 December in Los Angeles, already the 19th in UTC.
        let taken = try #require(ISO8601DateFormatter().date(from: "2026-12-19T05:00:00Z"))
        let built = ExtractionRequest(text: decoded.text, capturedAt: taken, timeZone: losAngeles, now: taken)
        #expect(built == decoded)

        let response = try Self.decode(ExtractionResponse.self, Self.json("extract-commitments", "response"))
        let first = try #require(response.commitments.first)
        #expect(first.counterparty == "Landlord")
        #expect(first.commitmentType == .firmPromise)
        #expect(first.commitmentCategory == .housing)
        #expect(first.deadline == "2026-12-25")
        #expect(first.amount == nil)
        #expect(response.commitments.last?.amount == Decimal(string: "1200.5"))
        let empty = try Self.json("extract-commitments", "empty_response")
        #expect(try Self.decode(ExtractionResponse.self, empty).commitments.isEmpty)
    }

    @Test("Purchases", arguments: [
        ("active", SubscriptionTier.proPlus, true), ("grace_period", .pro, true),
        ("expired", .free, true), ("revoked", .free, true), ("none", .free, false),
    ])
    func purchases(name: String, tier: SubscriptionTier, hasDate: Bool) throws {
        let response = try Self.decode(VerifyPurchaseResponse.self, Self.json("verify-purchase", "responses", name))
        #expect(response.effectiveTier == tier)
        #expect((response.expiresAt != nil) == hasDate)
        let request = try Self.json("verify-purchase", "requests", "apple")
        #expect(Self.same(try Self.encoded(VerifyPurchaseRequest(signedTransaction: "<StoreKit 2 JWS>")), request))
    }

    @Test("Every error body maps to its failure")
    func errors() throws {
        let cases = try #require(Self.json("errors") as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let body = try JSONSerialization.data(withJSONObject: #require(item["body"]))
            let code = try #require(APIErrorCode(body: body))
            let status = try #require(item["status"] as? Int)
            #expect(RetryPolicy.failure(status: status, code: code) == RetryPolicy.failure(status: status, code: nil))
        }
    }

    @Test("Commitments are pushed with every column and read back")
    func commitments() throws {
        let pushed = try #require(Self.json("sync-commitments", "push_request") as? [[String: Any]])
        let records = try Self.decode([CommitmentRecord].self, Self.json("sync-commitments", "response"))
        #expect(records.map(\.source) == [.shareSheet, .manual])
        #expect(records[0].updatedAt != nil)
        #expect(records[1].deletedAt != nil)
        for (record, expected) in zip(records, pushed) {
            var sent = try Self.encoded(record)
            var expected = expected
            #expect(Set(sent.keys) == Set(expected.keys))
            // The server replaces a deletion time with its own.
            #expect((sent["deleted_at"] is NSNull) == (expected["deleted_at"] is NSNull))
            sent["deleted_at"] = nil
            expected["deleted_at"] = nil
            #expect(Self.same(Self.comparable(sent), Self.comparable(expected)))
        }
    }

    /// The same instant may be spelled differently on both sides.
    private static func comparable(_ row: [String: Any]) -> [String: Any] {
        row.mapValues { value in
            guard let text = value as? String, let date = WireDate.date(text) else { return value }
            return WireDate.string(date)
        }
    }

    @Test("Entities")
    func entities() throws {
        let pushed = try #require(Self.json("sync-entities", "push_request") as? [[String: Any]])
        let records = try Self.decode([EntityRecord].self, Self.json("sync-entities", "response"))
        #expect(Self.same(Self.comparable(try Self.encoded(records[0])), Self.comparable(pushed[0])))
    }

    @Test("Dispute summary, device token and account deletion")
    func rest() throws {
        let dispute = try Self.decode(DisputeSummaryRequest.self, Self.json("generate-dispute-summary", "request"))
        #expect(dispute.commitments.first?.source == CommitmentSource.shareSheet.wireValue)
        let answer = try Self.json("generate-dispute-summary", "response")
        #expect(try !Self.decode(DisputeSummaryResponse.self, answer).summary.isEmpty)

        let device = try Self.json("register-device-token", "request")
        let token = try #require((device as? [String: String])?["p_token"])
        #expect(Self.same(try Self.encoded(RegisterDeviceRequest(token: token)), device))

        let deletion = try Self.json("delete-account", "request_with_apple_code")
        let code = try #require((deletion as? [String: String])?["apple_authorization_code"])
        #expect(Self.same(try Self.encoded(DeleteAccountRequest(appleAuthorizationCode: code)), deletion))
        let expected: [(String, Bool?)] = [("no_apple", nil), ("apple_revoked", true), ("apple_not_revoked", false)]
        for (name, revoked) in expected {
            let response = try Self.decode(DeleteAccountResponse.self, Self.json("delete-account", "responses", name))
            #expect(response == DeleteAccountResponse(deleted: true, appleTokenRevoked: revoked))
        }
    }
}
