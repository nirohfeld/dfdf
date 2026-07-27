import Foundation
import SwiftData

/// The final post-meeting intelligence pass.
///
/// Runs after transcription (and diarization, when enabled) settles. One
/// structured-output call to Claude turns the immutable transcript — plus
/// the rolling live state built during the meeting — into the durable
/// record: title, TLDR, notes, decisions, action items with evidence, and
/// the entities that feed Yogurt's long-term memory graph.
@MainActor
final class IntelligenceService {

    enum IntelligenceError: LocalizedError {
        case emptyTranscript

        var errorDescription: String? {
            switch self {
            case .emptyTranscript:
                return "Nothing was transcribed in this meeting, so there is nothing to summarize."
            }
        }
    }

    private let modelContext: ModelContext
    private let memory: MemoryService

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        self.memory = MemoryService(modelContext: modelContext)
    }

    func process(meeting: Meeting) async throws {
        let transcript = Self.renderTranscript(meeting)
        guard !transcript.isEmpty else {
            meeting.processingState = .ready
            try? modelContext.save()
            throw IntelligenceError.emptyTranscript
        }

        let memoryContext = memory.contextSnippet(for: meeting)
        let client = ClaudeService(model: SettingsStore.selectedModel)

        let json = try await client.complete(
            system: Self.systemPrompt(),
            user: Self.userPrompt(transcript: transcript, memoryContext: memoryContext, meeting: meeting),
            schema: Self.schema,
            maxTokens: 16000
        )

        let result = try JSONDecoder().decode(MeetingIntelligence.self, from: Data(json.utf8))

        meeting.tldr = result.tldr
        meeting.summaryMarkdown = result.summaryMarkdown
        if !result.title.isEmpty {
            meeting.title = result.title
        }
        memory.apply(result, to: meeting)

        meeting.processingState = .ready
        try? modelContext.save()
    }

    // MARK: Prompting

    private static func systemPrompt() -> String {
        """
        You are the intelligence layer of Yogurt, a macOS meeting companion. \
        You receive the final transcript of a meeting the user attended. \
        Lines are prefixed with a segment ID like [seg_12]. "You" is always \
        the user (microphone channel). Other speakers come from system audio \
        — labelled "Speaker 1", "Speaker 2", … or with real names when known. \
        Infer identities from context when people address each other by name.

        Your job is to build durable memory, not minutes. Extract only what \
        will matter next week: real commitments, real decisions, and the \
        people, companies, and projects involved. Be precise and conservative \
        — an empty list is better than an invented entry. Never include the \
        user themselves in the people list.

        Evidence: every decision and action item must cite the segment IDs it \
        came from in source_segment_ids. For due dates keep the phrasing \
        exactly as spoken in "due", and put an ISO yyyy-MM-dd date in \
        "deadline" only when it can be confidently inferred. status is \
        "proposed" unless the commitment was explicitly confirmed. The \
        transcript may mix languages (for example Hebrew and English); quote \
        names and terms as spoken, never translated. \
        \(SettingsStore.notesLanguage.promptInstruction) Keep the TLDR to \
        two or three sentences addressed to the user ("You agreed to…").
        """
    }

    private static func userPrompt(transcript: String, memoryContext: String, meeting: Meeting) -> String {
        var prompt = ""
        if !memoryContext.isEmpty {
            prompt += """
            Known context from previous meetings (use it to resolve names and \
            keep references consistent; do not repeat it in the summary):
            \(memoryContext)

            """
        }
        if let state = meeting.liveState, !state.isEmpty,
           let data = try? JSONEncoder().encode(state),
           let json = String(data: data, encoding: .utf8) {
            prompt += """
            Rolling state tracked during the meeting (segment IDs it cites \
            may be stale if the transcript was re-diarized — always cite the \
            final transcript below):
            \(json)

            """
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        prompt += """
        Meeting started \(formatter.string(from: meeting.startedAt)).

        Final transcript:
        \(transcript)
        """
        return prompt
    }

    /// JSON schema for the structured-output response. All fields required;
    /// "none" is expressed with empty strings and empty arrays.
    static let schema: JSONValue = {
        func str(_ description: String) -> JSONValue {
            .object(["type": .string("string"), "description": .string(description)])
        }
        func num(_ description: String) -> JSONValue {
            .object(["type": .string("number"), "description": .string(description)])
        }
        func strArray() -> JSONValue {
            .object(["type": .string("array"), "items": .object(["type": .string("string")])])
        }
        func arr(of item: JSONValue) -> JSONValue {
            .object(["type": .string("array"), "items": item])
        }
        func obj(_ properties: [String: JSONValue]) -> JSONValue {
            .object([
                "type": .string("object"),
                "properties": .object(properties),
                "required": .array(properties.keys.sorted().map { .string($0) }),
                "additionalProperties": .bool(false),
            ])
        }

        return obj([
            "title": str("Short, human title for the meeting (max ~8 words). Empty string if the transcript is too thin to name."),
            "tldr": str("2–3 sentence summary of what mattered, addressed to the user."),
            "summary_markdown": str("Full notes in Markdown: ## Context, ## Discussion, ## Decisions, ## Next steps. Omit sections with nothing real to say."),
            "people": arr(of: obj([
                "name": str("Person's name as best known."),
                "role": str("Role or title if mentioned, else empty."),
                "company": str("Company they belong to if mentioned, else empty."),
                "context": str("One durable fact worth remembering about them, else empty."),
            ])),
            "companies": arr(of: obj([
                "name": str("Company or organization name."),
                "context": str("One durable fact about the company from this meeting, else empty."),
            ])),
            "projects": arr(of: obj([
                "name": str("Project, initiative, or deal name."),
                "context": str("Current status or what changed this meeting, else empty."),
            ])),
            "decisions": arr(of: obj([
                "text": str("The decision, stated plainly."),
                "context": str("Why it was made or what it unblocks, else empty."),
                "source_segment_ids": strArray(),
            ])),
            "action_items": arr(of: obj([
                "title": str("The commitment, phrased as a task."),
                "owner": str("Name of who owns it; 'You' if the user does; empty if unclear."),
                "due": str("Due date exactly as spoken, else empty."),
                "deadline": str("ISO yyyy-MM-dd when confidently inferable, else empty."),
                "details": str("Any clarifying detail, else empty."),
                "status": str("'proposed' or 'confirmed'."),
                "confidence": num("Extraction confidence 0..1."),
                "source_segment_ids": strArray(),
            ])),
        ])
    }()

    // MARK: Transcript rendering

    /// Renders the immutable transcript with segment IDs and resolved
    /// speaker names, merged across channels by meeting-clock time.
    static func renderTranscript(_ meeting: Meeting) -> String {
        meeting.sortedSegments
            .map { segment in
                let speaker = meeting.displayName(forSpeaker: segment.speaker)
                return "[\(segment.localID)] \(speaker): \(segment.text)"
            }
            .joined(separator: "\n")
    }
}
