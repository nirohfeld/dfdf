import Foundation

/// Non-secret preferences, backed by UserDefaults. Secrets (Anthropic key,
/// dev OpenAI key, audio encryption keys) live in the Keychain.
enum SettingsStore {
    private static let defaults = UserDefaults.standard

    private enum Key {
        static let model = "yogurt.model"
        static let autoDetect = "yogurt.autoDetect"
        static let backendURL = "yogurt.backendURL"
        static let realtimeModel = "yogurt.realtimeModel"
        static let language = "yogurt.transcriptLanguage"
        static let notesLanguage = "yogurt.notesLanguage"
        static let retention = "yogurt.audioRetention"
        static let diarization = "yogurt.diarization"
        static let consent = "yogurt.consentAcknowledged"
    }

    // MARK: Note generation (Claude)

    static var selectedModel: ClaudeService.Model {
        get {
            guard let raw = defaults.string(forKey: Key.model),
                  let model = ClaudeService.Model(rawValue: raw)
            else { return ClaudeService.defaultModel }
            return model
        }
        set { defaults.set(newValue.rawValue, forKey: Key.model) }
    }

    // MARK: Transcription (OpenAI Realtime)

    /// Yogurt backend base URL, e.g. "https://api.yogurt.app". The desktop
    /// app never holds a permanent OpenAI key; it asks this backend for
    /// short-lived session credentials.
    static var backendURL: String {
        get { defaults.string(forKey: Key.backendURL) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespaces), forKey: Key.backendURL) }
    }

    enum RealtimeModel: String, CaseIterable, Identifiable {
        case gpt4oTranscribe = "gpt-4o-transcribe"
        case gpt4oMiniTranscribe = "gpt-4o-mini-transcribe"

        var id: String { rawValue }
        var displayName: String { rawValue }
    }

    static var realtimeModel: RealtimeModel {
        get {
            guard let raw = defaults.string(forKey: Key.realtimeModel),
                  let model = RealtimeModel(rawValue: raw)
            else { return .gpt4oTranscribe }
            return model
        }
        set { defaults.set(newValue.rawValue, forKey: Key.realtimeModel) }
    }

    /// Transcription language hint. Audio is transcribed as spoken, never
    /// translated; mixed Hebrew/English works in auto mode.
    enum TranscriptLanguage: String, CaseIterable, Identifiable {
        case auto
        case hebrew = "he"
        case english = "en"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .auto: return "Automatic (mixed languages OK)"
            case .hebrew: return "עברית"
            case .english: return "English"
            }
        }

        /// ISO code passed to the transcription session; nil lets the model
        /// detect and follow the spoken language.
        var code: String? { self == .auto ? nil : rawValue }
    }

    static var transcriptLanguage: TranscriptLanguage {
        get {
            guard let raw = defaults.string(forKey: Key.language),
                  let value = TranscriptLanguage(rawValue: raw)
            else { return .auto }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Key.language) }
    }

    /// Language for generated notes; the transcript itself always stays
    /// exactly as spoken.
    enum NotesLanguage: String, CaseIterable, Identifiable {
        case matchTranscript
        case english
        case hebrew

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .matchTranscript: return "Match the meeting's language"
            case .english: return "English"
            case .hebrew: return "עברית"
            }
        }

        var promptInstruction: String {
            switch self {
            case .matchTranscript:
                return "Write the notes in the dominant language of the transcript."
            case .english:
                return "Write the notes in English."
            case .hebrew:
                return "Write the notes in Hebrew."
            }
        }
    }

    static var notesLanguage: NotesLanguage {
        get {
            guard let raw = defaults.string(forKey: Key.notesLanguage),
                  let value = NotesLanguage(rawValue: raw)
            else { return .matchTranscript }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Key.notesLanguage) }
    }

    // MARK: Audio retention

    enum AudioRetention: String, CaseIterable, Identifiable {
        /// Keep encrypted audio only until post-meeting processing finishes.
        case untilProcessed
        /// Keep encrypted audio for 7 days (lets diarization be re-run).
        case sevenDays
        /// Never write audio to disk. Disables post-meeting diarization.
        case never

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .untilProcessed: return "Delete right after processing"
            case .sevenDays: return "Keep for 7 days"
            case .never: return "Never store audio"
            }
        }
    }

    static var audioRetention: AudioRetention {
        get {
            guard let raw = defaults.string(forKey: Key.retention),
                  let value = AudioRetention(rawValue: raw)
            else { return .untilProcessed }
            return value
        }
        set { defaults.set(newValue.rawValue, forKey: Key.retention) }
    }

    /// Post-meeting speaker diarization (gpt-4o-transcribe-diarize).
    /// Requires audio retention.
    static var diarizationEnabled: Bool {
        get {
            if defaults.object(forKey: Key.diarization) == nil { return true }
            return defaults.bool(forKey: Key.diarization)
        }
        set { defaults.set(newValue, forKey: Key.diarization) }
    }

    // MARK: Misc

    static var autoDetectMeetings: Bool {
        get {
            if defaults.object(forKey: Key.autoDetect) == nil { return true }
            return defaults.bool(forKey: Key.autoDetect)
        }
        set { defaults.set(newValue, forKey: Key.autoDetect) }
    }

    /// The user has acknowledged they are responsible for participant
    /// consent before recording.
    static var consentAcknowledged: Bool {
        get { defaults.bool(forKey: Key.consent) }
        set { defaults.set(newValue, forKey: Key.consent) }
    }
}
