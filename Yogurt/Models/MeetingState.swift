import Foundation

/// The rolling structured state of a meeting, updated every 30–60 seconds
/// during the call from newly completed transcript segments, and finalized
/// after the meeting ends.
///
/// The transcript is immutable ground truth produced by the transcription
/// service; this state is the intelligence layer's *interpretation* of it.
/// Every extracted item carries the segment IDs it came from.
struct MeetingState: Codable, Equatable {
    struct TrackedDecision: Codable, Equatable {
        var text: String
        var context: String
        var sourceSegmentIDs: [String]

        enum CodingKeys: String, CodingKey {
            case text, context
            case sourceSegmentIDs = "source_segment_ids"
        }
    }

    struct TrackedActionItem: Codable, Equatable {
        var task: String
        /// "You" for the user, a participant's name, or empty if unclear.
        var owner: String
        /// ISO date (yyyy-MM-dd) if confidently inferable, else empty.
        var deadline: String
        /// Due phrasing exactly as spoken ("by Thursday"), else empty.
        var dueAsSpoken: String
        /// "proposed" | "confirmed"
        var status: String
        /// 0…1
        var confidence: Double
        var sourceSegmentIDs: [String]

        enum CodingKeys: String, CodingKey {
            case task, owner, deadline, status, confidence
            case dueAsSpoken = "due_as_spoken"
            case sourceSegmentIDs = "source_segment_ids"
        }
    }

    var summary: String = ""
    var topics: [String] = []
    var decisions: [TrackedDecision] = []
    var actionItems: [TrackedActionItem] = []
    var openQuestions: [String] = []
    var risks: [String] = []

    enum CodingKeys: String, CodingKey {
        case summary, topics, decisions, risks
        case actionItems = "action_items"
        case openQuestions = "open_questions"
    }

    var isEmpty: Bool {
        summary.isEmpty && topics.isEmpty && decisions.isEmpty
            && actionItems.isEmpty && openQuestions.isEmpty && risks.isEmpty
    }
}
