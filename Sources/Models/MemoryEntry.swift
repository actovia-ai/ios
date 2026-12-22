import Foundation

/// The desktop's `memory_section` enum, in the order its Memory page groups entries.
public enum MemorySection: String, CaseIterable, Codable, Sendable {
    case profile, topic, person
}

public struct MemoryReference: JSONValueDecodable, Encodable {
    public let chatId: String
    public let messageId: String?
    public let detailIndex: Int?

    public init?(json: JSONValue) {
        guard let fields = JSONFields(json), let chatId = fields.nonEmpty("chatId") else { return nil }
        self.chatId = chatId
        messageId = fields.string("messageId")
        detailIndex = fields.int("detailIndex")
    }
}

/// Provenance for one editable detail. The reporting day is independent of the event's date.
public struct MemoryDetailEvidence: JSONValueDecodable, Encodable {
    public enum Role: String, Codable, Sendable {
        case user, assistant
    }

    public let detailIndex: Int
    public let role: Role
    public let reportedOn: String?
    public let reportedAt: String?

    public init(detailIndex: Int, role: Role, reportedOn: String? = nil, reportedAt: String? = nil) {
        self.detailIndex = detailIndex
        self.role = role
        self.reportedOn = reportedOn
        self.reportedAt = reportedAt
    }

    public init?(json: JSONValue) {
        guard let fields = JSONFields(json), let index = fields.int("detailIndex"), index >= 0,
            let role = fields.string("role").flatMap(Role.init(rawValue:)) else { return nil }
        self.init(detailIndex: index, role: role, reportedOn: fields.string("reportedOn"), reportedAt: fields.string("reportedAt"))
    }
}

public struct LinkedMemory: Decodable, Identifiable, Sendable {
    public let id: String
    public let key: String
    public let shared: Bool
}

/// One row of `GET /api/v1/memory` (the desktop's `MemoryItem`): a topic or person with a one-line summary and
/// bullet details. Only what the phone shows or edits is decoded.
public struct MemoryEntry: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    /// Raw, so an entry in a section this app does not know still decodes.
    public var section: String
    public var key: String
    public var summary: String
    public var details: [String]
    public var detailEvidence: [MemoryDetailEvidence]
    public var references: [MemoryReference]
    /// The desktop treats only an explicit `false` as disabled.
    public var isActive: Bool
    public var updatedAt: String?

    public init(
        id: String, section: String, key: String, summary: String = "", details: [String] = [],
        isActive: Bool = true, updatedAt: String? = nil, references: [MemoryReference] = [],
        detailEvidence: [MemoryDetailEvidence] = []
    ) {
        self.id = id
        self.section = section
        self.key = key
        self.summary = summary
        self.details = details
        self.detailEvidence = detailEvidence
        self.references = references
        self.isActive = isActive
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        id = try c.decode(String.self, forKey: "id")
        section = c.lenient(String.self, forKey: "section") ?? MemorySection.topic.rawValue
        key = c.lenient(String.self, forKey: "key") ?? ""
        summary = c.lenient(String.self, forKey: "summary") ?? ""
        details = c.lenient([String].self, forKey: "details") ?? []
        detailEvidence = c.lenient([MemoryDetailEvidence].self, forKey: "detailEvidence") ?? []
        references = c.lenient([MemoryReference].self, forKey: "references") ?? []
        isActive = c.lenient(Bool.self, forKey: "isActive") ?? true
        updatedAt = c.lenient(String.self, forKey: "updatedAt")
    }
}

/// The body of `POST /api/v1/memory` as the desktop's Memory page sends it (`source: "explicit"`).
public struct MemoryCreateBody: Encodable, Equatable, Sendable {
    public let section: String
    public let key: String
    public let summary: String
    public let details: [String]
    public let source = "explicit"

    public init(section: String, key: String, summary: String, details: [String]) {
        self.section = section
        self.key = key
        self.summary = summary
        self.details = details
    }

    private enum CodingKeys: String, CodingKey { case section, key, summary, details, source }
}

/// The body of `PATCH /api/v1/memory/:id`: only the fields being changed; the server sets exactly those.
public struct MemoryPatchBody: Encodable, Equatable, Sendable {
    public var key: String?
    public var summary: String?
    public var details: [String]?
    public var isActive: Bool?

    public init(key: String? = nil, summary: String? = nil, details: [String]? = nil, isActive: Bool? = nil) {
        self.key = key
        self.summary = summary
        self.details = details
        self.isActive = isActive
    }

    public var isEmpty: Bool { key == nil && summary == nil && details == nil && isActive == nil }
}

/// Stored source labels are for recall and do not belong in editable prose.
public enum MemoryDetailText {
    static func evidence(_ detail: String, at index: Int) -> MemoryDetailEvidence? {
        let pattern = #"^\[(User reported|Assistant replied)(?: · (\d{4}-\d{2}-\d{2}))?(?: · message [^\]]+)?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: detail, range: NSRange(detail.startIndex..., in: detail)),
            let roleRange = Range(match.range(at: 1), in: detail) else { return nil }
        let role: MemoryDetailEvidence.Role = detail[roleRange] == "User reported" ? .user : .assistant
        let day = Range(match.range(at: 2), in: detail).map { String(detail[$0]) }
        return MemoryDetailEvidence(detailIndex: index, role: role, reportedOn: day)
    }


    public static func display(_ detail: String) -> String {
        detail.replacingOccurrences(
            of: #"^\[(?:User reported|Assistant replied)(?: · \d{4}-\d{2}-\d{2})?(?: · message [^\]]+)?\]\s*"#,
            with: "", options: .regularExpression)
    }
}
