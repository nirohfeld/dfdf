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

    /// JSON-encoded `[String: String]` mapping raw speaker labels
    /// ("Speaker 1") to user-chosen names ("Dana"). Applied meeting-wide.
    var speakerNamesJSON: String = "{}"

    /// JSON-encoded `MeetingState` — the rolling structured state updated
    /// during the meeting and finalized afterwards.
    var liveStateJSON: String = ""

    /// Whether encrypted raw audio for this meeting is still on disk.
    var hasRetainedAudio: Bool = false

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

    /// Segments from both channels merged on the shared monotonic timeline.
    var sortedSegments: [TranscriptSegment] {
        segments.sorted { ($0.startMs, $0.timestamp) < ($1.startMs, $1.timestamp) }
    }

    var hasSummary: Bool { !tldr.isEmpty || !summaryMarkdown.isEmpty }

    // MARK: Speaker names

    var speakerNames: [String: String] {
        get {
            (try? JSONDecoder().decode([String: String].self, from: Data(speakerNamesJSON.utf8))) ?? [:]
        }
        set {
            speakerNamesJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "{}"
        }
    }

    func displayName(forSpeaker label: String) -> String {
        speakerNames[label] ?? label
    }

    func rename(speaker label: String, to name: String) {
        var names = speakerNames
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == label {
            names.removeValue(forKey: label)
        } else {
            names[label] = trimmed
        }
        speakerNames = names
    }

    // MARK: Live state

    var liveState: MeetingState? {
        get {
            guard !liveStateJSON.isEmpty else { return nil }
            return try? JSONDecoder().decode(MeetingState.self, from: Data(liveStateJSON.utf8))
        }
        set {
            guard let newValue,
                  let data = try? JSONEncoder().encode(newValue),
                  let json = String(data: data, encoding: .utf8)
            else {
                liveStateJSON = ""
                return
            }
            liveStateJSON = json
        }
    }
}

enum ProcessingState: String, Codable {
    /// Session in progress; transcript is still being written.
    case recording
    /// Ended; running diarization and/or the final intelligence pass.
    case processing
    /// Finished (or intelligence was skipped).
    case ready
    /// A post-meeting step failed; transcript is intact and retry is possible.
    case failed
}

// MARK: - Transcript

/// Which capture pipeline a segment came from.
enum AudioChannel: String, Codable {
    /// The user's microphone → guaranteed identity "You".
    case microphone
    /// System audio → remote participants.
    case system
}

@Model
final class TranscriptSegment {
    /// Stable per-meeting ID ("seg_12") used as evidence by the
    /// intelligence layer. Never regenerated.
    var localID: String = ""
    /// Wall-clock time, for display.
    var timestamp: Date = Date.now
    /// Milliseconds since meeting start on the shared monotonic clock.
    var startMs: Int = 0
    var endMs: Int = 0
    /// Raw value of `AudioChannel`.
    var channelRaw: String = AudioChannel.microphone.rawValue
    /// Raw speaker label: "You" for the mic channel; "Speaker N" for the
    /// system channel. Display names resolve through `Meeting.speakerNames`.
    var speaker: String = "You"
    var text: String = ""
    /// Final segments are the durable source of truth; provisional partials
    /// are never persisted, so stored segments are always final. Kept for
    /// forward compatibility with replaceable diarized transcripts.
    var isFinal: Bool = true
    /// Realtime item ID (or diarization segment ID) used for de-duplication.
    var remoteID: String = ""

    var meeting: Meeting?

    init(
        localID: String,
        timestamp: Date,
        startMs: Int,
        endMs: Int,
        channel: AudioChannel,
        speaker: String,
        text: String,
        remoteID: String = ""
    ) {
        self.localID = localID
        self.timestamp = timestamp
        self.startMs = startMs
        self.endMs = endMs
        self.channelRaw = channel.rawValue
        self.speaker = speaker
        self.text = text
        self.remoteID = remoteID
    }

    var channel: AudioChannel { AudioChannel(rawValue: channelRaw) ?? .microphone }
    var isMe: Bool { channel == .microphone }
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
    /// ISO 8601 date (yyyy-MM-dd) when one can be inferred confidently,
    /// else empty.
    var deadline: String = ""
    /// Lifecycle: "proposed", "confirmed", "done" (mirrors `isDone`).
    var status: String = "proposed"
    /// Extraction confidence 0…1 from the intelligence pass.
    var confidence: Double = 1.0
    /// Comma-joined transcript segment IDs this item was extracted from.
    var evidence: String = ""
    var isDone: Bool = false
    var createdAt: Date = Date.now

    var meeting: Meeting?
    var owner: Person?

    init(title: String, details: String = "", due: String = "") {
        self.title = title
        self.details = details
        self.due = due
    }

    var evidenceSegmentIDs: [String] {
        evidence.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}

@Model
final class Decision {
    var text: String = ""
    var context: String = ""
    /// Comma-joined transcript segment IDs this decision was extracted from.
    var evidence: String = ""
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
