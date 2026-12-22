import Foundation

/// One row of `/rest/v1/commitments`. `user_id`, `created_at` defaults and
/// `updated_at` belong to the server; every nullable column is always encoded,
/// so clearing a field on one device clears it on the others.
struct CommitmentRecord: Codable, Equatable, Sendable {
    var id: UUID
    var entityName: String
    var summary: String
    var fullText: String
    var deadline: Date?
    var dollarAmount: Decimal?
    var status: CommitmentStatus
    var confidence: Int
    var aiReasoning: String?
    var source: CommitmentSource
    var category: CommitmentCategory
    var screenshotDate: Date?
    var notes: String?
    var customStatusLabel: String?
    var createdAt: Date
    var deletedAt: Date?
    /// Server stamp. Present on records read from the server only.
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, summary, deadline, status, confidence, source, category, notes
        case entityName = "entity_name"
        case fullText = "full_text"
        case dollarAmount = "dollar_amount"
        case aiReasoning = "ai_reasoning"
        case screenshotDate = "screenshot_date"
        case customStatusLabel = "custom_status_label"
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
        case updatedAt = "updated_at"
        case calendarEventID = "calendar_event_id"
        case workflowID = "workflow_id"
    }
}

extension CommitmentRecord {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        entityName = try c.decode(String.self, forKey: .entityName)
        summary = try c.decode(String.self, forKey: .summary)
        fullText = try c.decodeIfPresent(String.self, forKey: .fullText) ?? ""
        deadline = try c.wireDate(.deadline)
        dollarAmount = try c.decodeIfPresent(Decimal.self, forKey: .dollarAmount).map(MoneyParser.roundedToCents)
        status = try CommitmentStatus(rawValue: c.decode(String.self, forKey: .status)) ?? .pending
        confidence = try c.decodeIfPresent(Int.self, forKey: .confidence) ?? 0
        aiReasoning = try c.decodeIfPresent(String.self, forKey: .aiReasoning)
        source = try c.decodeIfPresent(String.self, forKey: .source).flatMap(CommitmentSource.init(wireValue:)) ?? .manual
        category = try c.decodeIfPresent(String.self, forKey: .category)
            .flatMap(CommitmentCategory.init(rawValue:)) ?? .uncategorized
        screenshotDate = try c.wireDate(.screenshotDate)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        customStatusLabel = try c.decodeIfPresent(String.self, forKey: .customStatusLabel)
        createdAt = try c.wireDate(.createdAt) ?? .now
        deletedAt = try c.wireDate(.deletedAt)
        updatedAt = try c.wireDate(.updatedAt)
    }

    /// Encodes for upload, clamped to what the CHECK constraints accept.
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id.uuidString.lowercased(), forKey: .id)
        try c.encode(entityName.nonBlank(or: OnDeviceParser.unknownCounterparty), forKey: .entityName)
        try c.encode(summary.nonBlank(or: "Untitled commitment"), forKey: .summary)
        try c.encode(fullText, forKey: .fullText)
        try c.encode(deadline.map(WireDate.string), forKey: .deadline)
        let amount = dollarAmount.map { MoneyParser.roundedToCents(min(max($0, 0), MoneyParser.maximum)) }
        try c.encode(amount, forKey: .dollarAmount)
        try c.encode(status.rawValue, forKey: .status)
        try c.encode(max(0, min(10, confidence)), forKey: .confidence)
        try c.encode(aiReasoning, forKey: .aiReasoning)
        try c.encode(source.wireValue, forKey: .source)
        try c.encode(category.rawValue, forKey: .category)
        try c.encode(screenshotDate.map(WireDate.string), forKey: .screenshotDate)
        try c.encode(notes, forKey: .notes)
        try c.encode(customStatusLabel, forKey: .customStatusLabel)
        try c.encode(WireDate.string(createdAt), forKey: .createdAt)
        try c.encode(deletedAt.map(WireDate.string), forKey: .deletedAt)
        // Calendar events and workflows exist on one device only.
        try c.encodeNil(forKey: .calendarEventID)
        try c.encodeNil(forKey: .workflowID)
    }
}

/// One row of `/rest/v1/entities`.
struct EntityRecord: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var deletedAt: Date?
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name
        case createdAt = "created_at"
        case deletedAt = "deleted_at"
        case updatedAt = "updated_at"
    }
}

extension EntityRecord {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.wireDate(.createdAt) ?? .now
        deletedAt = try c.wireDate(.deletedAt)
        updatedAt = try c.wireDate(.updatedAt)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id.uuidString.lowercased(), forKey: .id)
        try c.encode(name.nonBlank(or: OnDeviceParser.unknownCounterparty), forKey: .name)
        try c.encode(WireDate.string(createdAt), forKey: .createdAt)
        try c.encode(deletedAt.map(WireDate.string), forKey: .deletedAt)
    }
}

/// One row of `/rest/v1/purged_ids`: deleted so long ago that the server
/// removed the row itself.
struct PurgedID: Decodable, Equatable, Sendable {
    let kind: String
    let id: UUID
}

protocol SyncRecord: Codable, Sendable {
    var id: UUID { get set }
    var deletedAt: Date? { get }
    var updatedAt: Date? { get }
}

extension CommitmentRecord: SyncRecord {}
extension EntityRecord: SyncRecord {}

private extension KeyedDecodingContainer {
    func wireDate(_ key: Key) throws -> Date? {
        guard let text = try decodeIfPresent(String.self, forKey: key) else { return nil }
        guard let date = WireDate.date(text) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Not an ISO 8601 timestamp")
        }
        return date
    }
}

private extension String {
    func nonBlank(or fallback: String) -> String {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : self
    }
}
