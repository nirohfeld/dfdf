import Foundation

/// Everything the final intelligence pass extracts from one meeting
/// transcript. Mirrors the JSON schema sent to Claude (see
/// `IntelligenceService.schema`). The LLM only interprets the transcript —
/// it never rewrites it — and every decision and action item carries the
/// transcript segment IDs it was extracted from.
struct MeetingIntelligence: Codable {
    struct PersonRef: Codable {
        let name: String
        let role: String
        let company: String
        let context: String
    }

    struct CompanyRef: Codable {
        let name: String
        let context: String
    }

    struct ProjectRef: Codable {
        let name: String
        let context: String
    }

    struct DecisionRef: Codable {
        let text: String
        let context: String
        let sourceSegmentIDs: [String]

        enum CodingKeys: String, CodingKey {
            case text, context
            case sourceSegmentIDs = "source_segment_ids"
        }
    }

    struct ActionItemRef: Codable {
        let title: String
        let owner: String
        /// Due phrasing exactly as spoken ("by Thursday"), else empty.
        let due: String
        /// ISO yyyy-MM-dd when confidently inferable, else empty.
        let deadline: String
        let details: String
        /// "proposed" | "confirmed"
        let status: String
        /// 0…1
        let confidence: Double
        let sourceSegmentIDs: [String]

        enum CodingKeys: String, CodingKey {
            case title, owner, due, deadline, details, status, confidence
            case sourceSegmentIDs = "source_segment_ids"
        }
    }

    let title: String
    let tldr: String
    let summaryMarkdown: String
    let people: [PersonRef]
    let companies: [CompanyRef]
    let projects: [ProjectRef]
    let decisions: [DecisionRef]
    let actionItems: [ActionItemRef]

    enum CodingKeys: String, CodingKey {
        case title
        case tldr
        case summaryMarkdown = "summary_markdown"
        case people
        case companies
        case projects
        case decisions
        case actionItems = "action_items"
    }
}
