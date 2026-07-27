import AVFoundation
import Foundation
import Observation
import SwiftData

/// Overall transcription-connection state shown to the user.
enum ConnectionStatus: Equatable {
    /// Streaming to the Realtime transcription API.
    case live
    /// Temporarily disconnected; audio is buffered and will be replayed.
    case reconnecting
    /// No connection — recording continues locally; transcription will
    /// happen post-meeting from the retained audio.
    case processingLocally

    var label: String {
        switch self {
        case .live: return "Live"
        case .reconnecting: return "Reconnecting"
        case .processingLocally: return "Processing locally"
        }
    }
}

/// Orchestrates a session end to end:
///
/// mic ─ AVAudioEngine ─┐                        ┌─ Realtime stream A ("You")
///                      ├─ normalize → ring/disk ┤
/// system ─ SCStream ───┘                        └─ Realtime stream B (remote)
///
/// Both channels share one monotonic clock so segments merge accurately.
/// Completed segments are persisted immediately; partials are UI-only.
/// On End Meeting: flush → drain finals → optional diarization → final
/// structured notes → audio retention policy.
@MainActor
@Observable
final class RecordingCoordinator {

    enum Status: Equatable {
        case idle
        case recording
        case processing
    }

    private(set) var status: Status = .idle
    private(set) var currentMeeting: Meeting?
    private(set) var startedAt: Date?
    private(set) var connectionStatus: ConnectionStatus = .live
    /// In-flight partial text per channel, shown live and never persisted.
    private(set) var micPartial = ""
    private(set) var systemPartial = ""
    /// What the post-meeting pipeline is currently doing.
    private(set) var processingStep = ""
    /// Most recent error worth surfacing.
    var lastError: String?

    private let micCapture = MicrophoneCapture()
    private let systemCapture = SystemAudioCapture()
    private var micNormalizer: AudioNormalizer?
    private var systemNormalizer: AudioNormalizer?
    private var micTranscriber: RealtimeTranscriber?
    private var systemTranscriber: RealtimeTranscriber?
    private var audioStore: MeetingAudioStore?
    private var clock: MeetingClock?
    private var liveIntelligence: LiveIntelligenceService?

    private var channelStatuses: [AudioChannel: ChannelStatus] = [:]
    private var seenRemoteIDs: Set<String> = []
    private var segmentCounter = 0

    private var modelContext: ModelContext?
    private var intelligence: IntelligenceService?
    private let credentials = TranscriptionCredentialProvider()

    func configure(modelContext: ModelContext, intelligence: IntelligenceService) {
        self.modelContext = modelContext
        self.intelligence = intelligence
        self.liveIntelligence = LiveIntelligenceService(modelContext: modelContext)
    }

    var isRecording: Bool { status == .recording }

    var elapsed: TimeInterval {
        guard let startedAt else { return 0 }
        return Date.now.timeIntervalSince(startedAt)
    }

    // MARK: Start

    func startSession(sourceApp: String? = nil) async {
        guard status == .idle, let modelContext else { return }
        lastError = nil

        guard credentials.isConfigured else {
            lastError = "Transcription isn't configured yet. Set the Yogurt backend URL (or a development key) in Settings."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            lastError = "Microphone permission is required. Enable it in System Settings → Privacy & Security."
            return
        }

        let meeting = Meeting(
            title: Self.defaultTitle(for: sourceApp),
            startedAt: .now,
            sourceApp: sourceApp
        )
        meeting.processingState = .recording
        modelContext.insert(meeting)
        try? modelContext.save()

        currentMeeting = meeting
        startedAt = .now
        status = .recording
        segmentCounter = 0
        seenRemoteIDs = []
        channelStatuses = [:]
        connectionStatus = .live

        let clock = MeetingClock()
        self.clock = clock

        let retain = SettingsStore.audioRetention != .never
        let store = MeetingAudioStore(meetingID: meeting.id, retainToDisk: retain)
        meeting.hasRetainedAudio = retain
        audioStore = store

        startChannel(.microphone, clock: clock, store: store)
        startChannel(.system, clock: clock, store: store)
        startCapture()

        liveIntelligence?.start(meeting: meeting)
    }

    private func startChannel(_ channel: AudioChannel, clock: MeetingClock, store: MeetingAudioStore) {
        let transcriber = RealtimeTranscriber(
            channel: channel,
            credentials: credentials,
            model: SettingsStore.realtimeModel.rawValue,
            language: SettingsStore.transcriptLanguage.code
        )
        transcriber.replaySource = { [weak store] fromMs in
            store?.replayFrames(channel: channel, fromMs: fromMs) ?? []
        }
        transcriber.onPartial = { [weak self] text in
            if channel == .microphone { self?.micPartial = text } else { self?.systemPartial = text }
        }
        transcriber.onFinal = { [weak self] segment in
            self?.appendSegment(segment, channel: channel)
        }
        transcriber.onStatus = { [weak self] channelStatus in
            self?.channelStatuses[channel] = channelStatus
            self?.recomputeConnectionStatus()
        }

        let normalizer = AudioNormalizer(clock: clock) { [weak store, weak transcriber] frame in
            store?.append(frame, channel: channel)
            transcriber?.enqueue(frame)
        }

        if channel == .microphone {
            micTranscriber = transcriber
            micNormalizer = normalizer
        } else {
            systemTranscriber = transcriber
            systemNormalizer = normalizer
        }
        transcriber.start()
    }

    private func startCapture() {
        do {
            try micCapture.start { [weak self] buffer in
                self?.micNormalizer?.ingest(buffer)
            }
        } catch {
            lastError = "Could not start the microphone: \(error.localizedDescription)"
        }

        Task {
            do {
                try await systemCapture.start { [weak self] buffer in
                    self?.systemNormalizer?.ingest(buffer)
                }
            } catch {
                await MainActor.run {
                    self.lastError = "System audio unavailable — Yogurt can only hear your side. Grant Screen Recording permission in System Settings to fix this."
                }
            }
        }
    }

    // MARK: Segments

    private func appendSegment(_ segment: RealtimeFinalSegment, channel: AudioChannel) {
        guard let meeting = currentMeeting else { return }

        // Duplicate prevention: item IDs repeat when events re-deliver, and
        // replayed audio after a reconnect can re-transcribe a span.
        guard !seenRemoteIDs.contains(segment.itemID) else { return }
        seenRemoteIDs.insert(segment.itemID)
        if overlapsExisting(segment, channel: channel, in: meeting) { return }

        segmentCounter += 1
        let record = TranscriptSegment(
            localID: "seg_\(segmentCounter)",
            timestamp: .now,
            startMs: segment.startMs,
            endMs: segment.endMs,
            channel: channel,
            speaker: channel == .microphone ? "You" : "Speaker 1",
            text: segment.text,
            remoteID: segment.itemID
        )
        record.meeting = meeting
        modelContext?.insert(record)
        try? modelContext?.save()
    }

    private func overlapsExisting(
        _ segment: RealtimeFinalSegment, channel: AudioChannel, in meeting: Meeting
    ) -> Bool {
        let span = max(segment.endMs - segment.startMs, 1)
        for existing in meeting.segments where existing.channel == channel {
            let overlap = min(existing.endMs, segment.endMs) - max(existing.startMs, segment.startMs)
            if overlap * 100 / span > 60, existing.text == segment.text {
                return true
            }
        }
        return false
    }

    private func recomputeConnectionStatus() {
        let statuses = [channelStatuses[.microphone], channelStatuses[.system]].compactMap { $0 }
        if statuses.contains(.live) {
            connectionStatus = statuses.contains(.reconnecting) ? .reconnecting : .live
        } else if statuses.contains(.reconnecting) || statuses.contains(.connecting) {
            connectionStatus = .reconnecting
        } else {
            connectionStatus = .processingLocally
        }
    }

    // MARK: Stop & post-meeting pipeline

    func stopSession() async {
        guard status == .recording, let meeting = currentMeeting else { return }
        status = .processing
        processingStep = "Finishing transcription…"

        // 1. Stop capture, 2. flush pending buffers.
        micCapture.stop()
        await systemCapture.stop()
        micNormalizer?.flush()
        systemNormalizer?.flush()

        // 3. Wait for final transcript events.
        liveIntelligence?.stop()
        if let micTranscriber { await micTranscriber.stop() }
        if let systemTranscriber { await systemTranscriber.stop() }
        micTranscriber = nil
        systemTranscriber = nil
        micNormalizer = nil
        systemNormalizer = nil
        micPartial = ""
        systemPartial = ""

        meeting.endedAt = .now
        meeting.processingState = .processing
        try? modelContext?.save()

        currentMeeting = nil
        startedAt = nil

        let store = audioStore
        audioStore = nil
        store?.close()

        Task { [weak self] in
            await self?.runPostMeetingPipeline(meeting: meeting, store: store)
        }
    }

    private func runPostMeetingPipeline(meeting: Meeting, store: MeetingAudioStore?) async {
        // 4a. Fallback: the network was down for the whole meeting and
        // nothing was transcribed live — upload the retained audio instead.
        if meeting.segments.isEmpty, let store, meeting.hasRetainedAudio {
            processingStep = "Transcribing from local recording…"
            await transcribeRetainedAudio(meeting: meeting, store: store)
        }

        // 4b. Optional post-meeting diarization for better speaker
        // separation on the system channel.
        if SettingsStore.diarizationEnabled,
           let store, meeting.hasRetainedAudio,
           meeting.segments.contains(where: { $0.channel == .system }),
           let systemPCM = store.retainedPCM(channel: .system), !systemPCM.isEmpty {
            processingStep = "Separating speakers…"
            await applyDiarization(meeting: meeting, systemPCM: systemPCM)
        }

        // 6. Final structured notes.
        processingStep = "Writing notes…"
        do {
            try await intelligence?.process(meeting: meeting)
        } catch {
            meeting.processingState = .failed
            lastError = error.localizedDescription
        }

        // 8. Retention: delete raw audio per the user's preference.
        if SettingsStore.audioRetention == .untilProcessed {
            store?.deleteRetainedAudio()
            meeting.hasRetainedAudio = false
        }

        try? modelContext?.save()
        processingStep = ""
        status = .idle
    }

    /// 5. Replace the rough system-channel segments with diarized,
    /// speaker-labelled ones. Microphone segments ("You") are untouched and
    /// the meeting timeline is preserved.
    private func applyDiarization(meeting: Meeting, systemPCM: Data) async {
        do {
            let service = DiarizationService(credentials: credentials)
            let diarized = try await service.diarize(systemPCM: systemPCM)
            guard !diarized.isEmpty else { return }

            for segment in meeting.segments where segment.channel == .system {
                modelContext?.delete(segment)
            }
            for (index, segment) in diarized.enumerated() {
                let record = TranscriptSegment(
                    localID: "dseg_\(index + 1)",
                    timestamp: meeting.startedAt.addingTimeInterval(Double(segment.startMs) / 1000),
                    startMs: segment.startMs,
                    endMs: segment.endMs,
                    channel: .system,
                    speaker: segment.speakerLabel,
                    text: segment.text,
                    remoteID: "diarized"
                )
                record.meeting = meeting
                modelContext?.insert(record)
            }
            try? modelContext?.save()
        } catch {
            // Diarization is an enhancement; the live transcript stands.
            lastError = error.localizedDescription
        }
    }

    /// Post-meeting upload fallback for meetings recorded fully offline.
    private func transcribeRetainedAudio(meeting: Meeting, store: MeetingAudioStore) async {
        let service = DiarizationService(credentials: credentials)

        if let micPCM = store.retainedPCM(channel: .microphone), !micPCM.isEmpty,
           let text = try? await service.transcribeWhole(pcm: micPCM), !text.isEmpty {
            segmentCounter += 1
            let record = TranscriptSegment(
                localID: "seg_\(segmentCounter)",
                timestamp: meeting.startedAt,
                startMs: 0,
                endMs: micPCM.count / MeetingClock.bytesPerMs,
                channel: .microphone,
                speaker: "You",
                text: text,
                remoteID: "offline-mic"
            )
            record.meeting = meeting
            modelContext?.insert(record)
        }
        // The system channel goes through diarization in the next step,
        // which yields timestamps and speaker labels in one pass.
        try? modelContext?.save()
    }

    /// Re-run the final intelligence pass on a meeting whose first pass
    /// failed (or that predates configuration).
    func reprocess(_ meeting: Meeting) {
        meeting.processingState = .processing
        try? modelContext?.save()
        let intelligence = intelligence
        Task { [weak self] in
            do {
                try await intelligence?.process(meeting: meeting)
            } catch {
                meeting.processingState = .failed
                self?.lastError = error.localizedDescription
            }
            try? self?.modelContext?.save()
        }
    }

    private static func defaultTitle(for sourceApp: String?) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE h:mm a"
        let time = formatter.string(from: .now)
        if let sourceApp { return "\(sourceApp) meeting · \(time)" }
        return "Meeting · \(time)"
    }
}
