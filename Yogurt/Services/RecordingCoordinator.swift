import AVFoundation
import Foundation
import Observation
import SwiftData

/// Orchestrates a live session: microphone + system audio capture, dual
/// transcription streams, transcript persistence, and the post-meeting
/// intelligence pass.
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
    /// In-flight partial text per stream, shown live and never persisted.
    private(set) var micPartial = ""
    private(set) var systemPartial = ""
    /// Most recent error worth surfacing (capture failure, intelligence failure).
    var lastError: String?

    private let micCapture = MicrophoneCapture()
    private let systemCapture = SystemAudioCapture()
    private var micEngine: TranscriptionEngine?
    private var systemEngine: TranscriptionEngine?

    private var modelContext: ModelContext?
    private var intelligence: IntelligenceService?

    func configure(modelContext: ModelContext, intelligence: IntelligenceService) {
        self.modelContext = modelContext
        self.intelligence = intelligence
    }

    var isRecording: Bool { status == .recording }

    var elapsed: TimeInterval {
        guard let startedAt else { return 0 }
        return Date.now.timeIntervalSince(startedAt)
    }

    // MARK: Session lifecycle

    func startSession(sourceApp: String? = nil) async {
        guard status == .idle, let modelContext else { return }
        lastError = nil

        guard await TranscriptionEngine.requestAuthorization() else {
            lastError = "Speech recognition permission is required. Enable it in System Settings → Privacy & Security."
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

        startEngines(for: meeting)
    }

    func stopSession() async {
        guard status == .recording, let meeting = currentMeeting else { return }
        status = .processing

        micEngine?.stop()
        systemEngine?.stop()
        micCapture.stop()
        await systemCapture.stop()
        micEngine = nil
        systemEngine = nil
        micPartial = ""
        systemPartial = ""

        meeting.endedAt = .now
        meeting.processingState = .processing
        try? modelContext?.save()

        currentMeeting = nil
        startedAt = nil

        // Run the intelligence pass in the background; the meeting stays
        // visible with its transcript regardless of the outcome.
        let intelligence = intelligence
        Task { [weak self] in
            do {
                try await intelligence?.process(meeting: meeting)
            } catch {
                meeting.processingState = .failed
                await MainActor.run { self?.lastError = error.localizedDescription }
            }
            await MainActor.run {
                try? self?.modelContext?.save()
                self?.status = .idle
            }
        }
    }

    /// Re-run the intelligence pass on a meeting whose first pass failed
    /// (or that predates an API key being configured).
    func reprocess(_ meeting: Meeting) {
        meeting.processingState = .processing
        try? modelContext?.save()
        let intelligence = intelligence
        Task { [weak self] in
            do {
                try await intelligence?.process(meeting: meeting)
            } catch {
                meeting.processingState = .failed
                await MainActor.run { self?.lastError = error.localizedDescription }
            }
            await MainActor.run { try? self?.modelContext?.save() }
        }
    }

    // MARK: Capture plumbing

    private func startEngines(for meeting: Meeting) {
        let mic = TranscriptionEngine(source: .microphone)
        mic.onFinal = { [weak self] text, timestamp in
            Task { @MainActor in self?.appendSegment(speaker: "You", text: text, timestamp: timestamp) }
        }
        mic.onPartial = { [weak self] text in
            Task { @MainActor in self?.micPartial = text }
        }
        micEngine = mic
        mic.start()

        let system = TranscriptionEngine(source: .system)
        system.onFinal = { [weak self] text, timestamp in
            Task { @MainActor in self?.appendSegment(speaker: "Them", text: text, timestamp: timestamp) }
        }
        system.onPartial = { [weak self] text in
            Task { @MainActor in self?.systemPartial = text }
        }
        systemEngine = system
        system.start()

        do {
            try micCapture.start { [weak mic] buffer in mic?.append(buffer) }
        } catch {
            lastError = "Could not start the microphone: \(error.localizedDescription)"
        }

        Task {
            do {
                try await systemCapture.start { [weak system] buffer in system?.append(buffer) }
            } catch {
                // Screen Recording permission missing or capture failed. The
                // session still works with mic-only audio.
                await MainActor.run {
                    self.lastError = "System audio unavailable — Yogurt can only hear your side. Grant Screen Recording permission in System Settings to fix this."
                }
            }
        }
    }

    private func appendSegment(speaker: String, text: String, timestamp: Date) {
        guard let meeting = currentMeeting else { return }
        let segment = TranscriptSegment(timestamp: timestamp, speaker: speaker, text: text)
        segment.meeting = meeting
        modelContext?.insert(segment)
        try? modelContext?.save()
    }

    private static func defaultTitle(for sourceApp: String?) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE h:mm a"
        let time = formatter.string(from: .now)
        if let sourceApp { return "\(sourceApp) meeting · \(time)" }
        return "Meeting · \(time)"
    }
}
