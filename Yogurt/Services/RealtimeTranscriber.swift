import Foundation

/// Connection state of one transcription channel, surfaced in the UI.
enum ChannelStatus: Equatable {
    case idle
    case connecting
    /// Streaming and receiving events.
    case live
    /// Connection dropped; audio is buffering locally and will be replayed.
    case reconnecting
    case stopped
}

/// A completed (durable) transcript segment from the Realtime connection.
struct RealtimeFinalSegment {
    let itemID: String
    let text: String
    /// Meeting-clock milliseconds.
    let startMs: Int
    let endMs: Int
}

/// One transcription-only Realtime session over WebSocket for one audio
/// channel (microphone or system audio).
///
/// Streams ~100 ms pcm16 frames continuously and listens for incremental
/// transcript deltas, completed segments, VAD turn boundaries, and errors.
/// Incremental text is provisional; completed segments are the source of
/// truth. On connection loss it reconnects with backoff and replays audio
/// (via `replaySource`) from the last completed segment, so nothing is lost
/// — only delayed.
final class RealtimeTranscriber: @unchecked Sendable {

    // MARK: Protocol constants (kept in one place — API shapes evolve)

    private enum Wire {
        static let endpoint = "wss://api.openai.com/v1/realtime?intent=transcription"
        static let betaHeader = ("OpenAI-Beta", "realtime=v1")

        static let sessionUpdate = "transcription_session.update"
        static let appendAudio = "input_audio_buffer.append"
        static let commitAudio = "input_audio_buffer.commit"

        static let speechStarted = "input_audio_buffer.speech_started"
        static let speechStopped = "input_audio_buffer.speech_stopped"
        static let transcriptDelta = "conversation.item.input_audio_transcription.delta"
        static let transcriptCompleted = "conversation.item.input_audio_transcription.completed"
        static let errorEvent = "error"
    }

    let channel: AudioChannel

    // Callbacks are invoked on the main actor.
    var onPartial: (@MainActor (String) -> Void)?
    var onFinal: (@MainActor (RealtimeFinalSegment) -> Void)?
    var onStatus: (@MainActor (ChannelStatus) -> Void)?
    /// Frames to replay after a reconnect, given the last committed ms.
    var replaySource: ((Int) -> [AudioFrame])?

    private let credentials: TranscriptionCredentialProvider
    private let model: String
    private let language: String?

    private let queue = DispatchQueue(label: "app.yogurt.realtime")
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var status: ChannelStatus = .idle
    private var shouldRun = false
    private var reconnectAttempt = 0

    /// Offset (meeting-clock ms) of the first audio byte sent on the
    /// *current* socket. Event times are relative to the session's audio
    /// stream; adding the epoch maps them onto the meeting timeline.
    private var sessionEpochMs = 0
    private var sessionStreamedMs = 0
    private var epochInitialized = false

    /// End of the last completed segment — the replay point after drops.
    private(set) var lastCommittedMs = 0

    /// item_id → (startMs, endMs) collected from VAD events.
    private var itemTimes: [String: (start: Int, end: Int)] = [:]
    private var lastSpeechStartMs = 0
    private var partialText = ""

    init(
        channel: AudioChannel,
        credentials: TranscriptionCredentialProvider,
        model: String,
        language: String?
    ) {
        self.channel = channel
        self.credentials = credentials
        self.model = model
        self.language = language
    }

    // MARK: Lifecycle

    func start() {
        queue.async { [self] in
            guard !shouldRun else { return }
            shouldRun = true
            reconnectAttempt = 0
            connect()
        }
    }

    /// Graceful stop: flush the audio buffer, give the server a moment to
    /// deliver final transcript events, then close.
    func stop() async {
        queue.sync { shouldRun = false }
        send(json: ["type": .string(Wire.commitAudio)])
        try? await Task.sleep(for: .seconds(2.5))
        queue.sync {
            socket?.cancel(with: .normalClosure, reason: nil)
            socket = nil
            setStatus(.stopped)
        }
    }

    /// Thread-safe: called from the audio pipeline for every frame.
    func enqueue(_ frame: AudioFrame) {
        queue.async { [self] in
            guard status == .live else { return }
            sendAudio(frame)
        }
    }

    // MARK: Connection

    private func connect() {
        setStatus(reconnectAttempt == 0 ? .connecting : .reconnecting)

        Task {
            do {
                let token = try await credentials.realtimeToken(channel: channel, model: model)
                queue.async { [self] in
                    guard shouldRun else { return }
                    open(token: token)
                }
            } catch {
                queue.async { [self] in scheduleReconnect() }
            }
        }
    }

    private func open(token: String) {
        guard let url = URL(string: Wire.endpoint) else { return }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Wire.betaHeader.1, forHTTPHeaderField: Wire.betaHeader.0)

        let session = URLSession(configuration: .default)
        let socket = session.webSocketTask(with: request)
        self.session = session
        self.socket = socket
        epochInitialized = false
        sessionStreamedMs = 0
        socket.resume()

        configureSession()
        receiveLoop(on: socket)

        setStatus(.live)
        reconnectAttempt = 0
        replayPending()
    }

    private func configureSession() {
        var transcription: [String: JSONValue] = ["model": .string(model)]
        if let language {
            transcription["language"] = .string(language)
        }
        // Transcribe as spoken — never translate. Mixed Hebrew/English with
        // technical terms is expected; the hint keeps product names intact.
        transcription["prompt"] = .string(
            "Transcribe exactly as spoken, in the original language. "
            + "Speech may mix Hebrew and English and include technical terms and product names."
        )

        let sessionConfig: [String: JSONValue] = [
            "input_audio_format": .string("pcm16"),
            "input_audio_transcription": .object(transcription),
            "turn_detection": .object([
                "type": .string("server_vad"),
                "threshold": .number(0.5),
                "prefix_padding_ms": .int(300),
                "silence_duration_ms": .int(500),
            ]),
            "input_audio_noise_reduction": .object([
                // The mic is close-talking; system audio behaves like a
                // conference-room feed.
                "type": .string(channel == .microphone ? "near_field" : "far_field"),
            ]),
        ]
        send(json: [
            "type": .string(Wire.sessionUpdate),
            "session": .object(sessionConfig),
        ])
    }

    private func replayPending() {
        guard let replaySource else { return }
        let frames = replaySource(lastCommittedMs)
        for frame in frames {
            sendAudio(frame)
        }
    }

    private func scheduleReconnect() {
        socket?.cancel(with: .abnormalClosure, reason: nil)
        socket = nil
        guard shouldRun else { return }
        setStatus(.reconnecting)
        reconnectAttempt += 1
        let delay = min(pow(2.0, Double(reconnectAttempt - 1)), 30.0)
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard shouldRun else { return }
            connect()
        }
    }

    // MARK: Sending

    private func sendAudio(_ frame: AudioFrame) {
        if !epochInitialized {
            sessionEpochMs = frame.startMs
            epochInitialized = true
        }
        sessionStreamedMs += frame.durationMs
        send(json: [
            "type": .string(Wire.appendAudio),
            "audio": .string(frame.data.base64EncodedString()),
        ])
    }

    private func send(json: [String: JSONValue]) {
        queue.async { [self] in
            guard let socket else { return }
            guard let data = try? JSONEncoder().encode(JSONValue.object(json)),
                  let text = String(data: data, encoding: .utf8)
            else { return }
            socket.send(.string(text)) { [weak self] error in
                if error != nil {
                    self?.queue.async { self?.scheduleReconnect() }
                }
            }
        }
    }

    // MARK: Receiving

    private func receiveLoop(on socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.socket === socket else { return }
                switch result {
                case .failure:
                    self.scheduleReconnect()
                case .success(let message):
                    if case .string(let text) = message {
                        self.handle(eventText: text)
                    } else if case .data(let data) = message,
                              let text = String(data: data, encoding: .utf8) {
                        self.handle(eventText: text)
                    }
                    self.receiveLoop(on: socket)
                }
            }
        }
    }

    private func handle(eventText: String) {
        guard let event = try? JSONDecoder().decode(JSONValue.self, from: Data(eventText.utf8)),
              let type = event["type"]?.stringValue
        else { return }

        switch type {
        case Wire.speechStarted:
            let ms = intValue(event["audio_start_ms"]) ?? (sessionStreamedMs)
            lastSpeechStartMs = sessionEpochMs + ms
            if let itemID = event["item_id"]?.stringValue {
                itemTimes[itemID] = (start: lastSpeechStartMs, end: lastSpeechStartMs)
            }

        case Wire.speechStopped:
            let ms = intValue(event["audio_end_ms"]) ?? sessionStreamedMs
            let end = sessionEpochMs + ms
            if let itemID = event["item_id"]?.stringValue, var times = itemTimes[itemID] {
                times.end = end
                itemTimes[itemID] = times
            }

        case Wire.transcriptDelta:
            if let delta = event["delta"]?.stringValue {
                partialText += delta
                let text = partialText
                Task { @MainActor [onPartial] in onPartial?(text) }
            }

        case Wire.transcriptCompleted:
            let itemID = event["item_id"]?.stringValue ?? UUID().uuidString
            let transcript = event["transcript"]?.stringValue ?? partialText
            partialText = ""
            let times = itemTimes.removeValue(forKey: itemID)
                ?? (start: lastSpeechStartMs, end: sessionEpochMs + sessionStreamedMs)
            lastCommittedMs = max(lastCommittedMs, times.end)
            let segment = RealtimeFinalSegment(
                itemID: itemID,
                text: transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                startMs: times.start,
                endMs: times.end
            )
            Task { @MainActor [onPartial, onFinal] in
                onPartial?("")
                if !segment.text.isEmpty { onFinal?(segment) }
            }

        case Wire.errorEvent:
            // Fatal session errors surface as a dropped connection; the
            // reconnect path owns recovery.
            break

        default:
            break
        }
    }

    private func intValue(_ value: JSONValue?) -> Int? {
        switch value {
        case .int(let int): return int
        case .number(let double): return Int(double)
        default: return nil
        }
    }

    // MARK: Status

    private func setStatus(_ new: ChannelStatus) {
        guard status != new else { return }
        status = new
        Task { @MainActor [onStatus] in onStatus?(new) }
    }
}
