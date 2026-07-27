import Foundation
import SwiftData

// MARK: - Meeting

@Model
final class Meeting {
    var id: UUID = UUID()
    var title: String = "Untitled meeting"
    var startedAt: Date = Date.now
    var endedAt: Date?
    /// Conferencing app that was frontmost when the session started, if any.
    var sourceApp: String?

    /// One-paragraph "what mattered" summary.
    var tldr: String = ""
    /// Full structured notes as Markdown.
    var summaryMarkdown: String = ""
    /// Raw value of `ProcessingState`.
    var processingStateRaw: String = ProcessingState.recording.rawValue

    @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.meeting)
    var segments: [TranscriptSegment] = []

    @Relationship(deleteRule: .cascade, inverse: \ActionItem.meeting)
    var actionItems: [ActionItem] = []

    @Relationship(deleteRule: .cascade, inverse: \Decision.meeting)
    var decisions: [Decision] = []

    var people: [Person] = []
    var companies: [Company] = []
    var projects: [Project] = []

    init(title: String = "Untitled meeting", startedAt: Date = .now, sourceApp: String? = nil) {
        self.title = title
        self.startedAt = startedAt
        self.sourceApp = sourceApp
    }

    var processingState: ProcessingState {
        get { ProcessingState(rawValue: processingStateRaw) ?? .ready }
        set { processingStateRaw = newValue.rawValue }
    }

    var duration: TimeInterval? {
        guard let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    var sortedSegments: [TranscriptSegment] {
        segments.sorted { $0.timestamp < $1.timestamp }
    }

    var hasSummary: Bool { !tldr.isEmpty || !summaryMarkdown.isEmpty }
}

enum ProcessingState: String, Codable {
    /// Session in progress; transcript is still being written.
    case recording
    /// Ended; waiting for or running the intelligence pass.
    case processing
    /// Intelligence pass finished (or was skipped).
    case ready
    /// Intelligence pass failed; transcript is intact and retry is possible.
    case failed
}

// MARK: - Transcript

@Model
final class TranscriptSegment {
    var timestamp: Date = Date.now
    /// "You" for microphone audio, "Them" for system audio.
    var speaker: String = "You"
    var text: String = ""
    var meeting: Meeting?

    init(timestamp: Date, speaker: String, text: String) {
        self.timestamp = timestamp
        self.speaker = speaker
        self.text = text
    }

    var isMe: Bool { speaker == "You" }
}

// MARK: - Memory entities

@Model
final class Person {
    var name: String = ""
    /// Lowercased, whitespace-collapsed key used for cross-meeting linking.
    var normalizedName: String = ""
    var role: String = ""
    /// Accumulated free-form context ("prefers async updates", "owns billing").
    var notes: String = ""
    var firstSeen: Date = Date.now
    var lastSeen: Date = Date.now

    var company: Company?

    @Relationship(inverse: \Meeting.people)
    var meetings: [Meeting] = []

    @Relationship(inverse: \ActionItem.owner)
    var ownedActionItems: [ActionItem] = []

    init(name: String) {
        self.name = name
        self.normalizedName = Self.normalize(name)
    }

    static func normalize(_ name: String) -> String {
        name.lowercased()
            .split(separator: " ")
            .joined(separator: " ")
    }
}

@Model
final class Company {
    var name: String = ""
    var normalizedName: String = ""
    var notes: String = ""
    var firstSeen: Date = Date.now
    var lastSeen: Date = Date.now

    @Relationship(inverse: \Person.company)
    var people: [Person] = []

    @Relationship(inverse: \Meeting.companies)
    var meetings: [Meeting] = []

    init(name: String) {
        self.name = name
        self.normalizedName = Person.normalize(name)
    }
}

@Model
final class Project {
    var name: String = ""
    var normalizedName: String = ""
    /// Rolling context — what the project is and where it stands.
    var notes: String = ""
    var firstSeen: Date = Date.now
    var lastSeen: Date = Date.now

    @Relationship(inverse: \Meeting.projects)
    var meetings: [Meeting] = []

    init(name: String) {
        self.name = name
        self.normalizedName = Person.normalize(name)
    }
}

// MARK: - Outcomes

@Model
final class ActionItem {
    var title: String = ""
    var details: String = ""
    /// Due date as spoken ("by Friday", "before the QBR") — kept verbatim
    /// because human phrasing carries more meaning than a guessed date.
    var due: String = ""
    var isDone: Bool = false
    var createdAt: Date = Date.now

    var meeting: Meeting?
    var owner: Person?

    init(title: String, details: String = "", due: String = "") {
        self.title = title
        self.details = details
        self.due = due
    }
}

@Model
final class Decision {
    var text: String = ""
    var context: String = ""
    var createdAt: Date = Date.now
    var meeting: Meeting?

    init(text: String, context: String = "") {
        self.text = text
        self.context = context
    }
}

// MARK: - Schema

enum YogurtSchema {
    static let models: [any PersistentModel.Type] = [
        Meeting.self,
        TranscriptSegment.self,
        Person.self,
        Company.self,
        Project.self,
        ActionItem.self,
        Decision.self,
    ]
}
