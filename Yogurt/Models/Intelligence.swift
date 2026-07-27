import Foundation

/// Everything the intelligence pass extracts from one meeting transcript.
/// Mirrors the JSON schema sent to Claude (see `IntelligenceService.schema`).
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
    }

    struct ActionItemRef: Codable {
        let title: String
        let owner: String
        let due: String
        let details: String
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
