import AVFoundation
import Foundation
import Speech

/// Streams one audio source through SFSpeechRecognizer, preferring on-device
/// recognition so meeting audio never leaves the Mac.
///
/// Apple's recognizer caps individual streaming requests (~1 minute), so the
/// engine transparently rotates requests: whenever a result is final — or a
/// safety timer fires — the current utterance is committed via `onFinal` and
/// a fresh request begins.
final class TranscriptionEngine {
    let source: AudioSource

    /// Called with each committed utterance.
    var onFinal: ((String, Date) -> Void)?
    /// Called with in-flight partial text (may be replaced or cleared).
    var onPartial: ((String) -> Void)?

    private let recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var utteranceStart = Date.now
    private var lastPartial = ""
    private var rotationTimer: Timer?
    private var isRunning = false

    init(source: AudioSource, locale: Locale = .current) {
        self.source = source
        self.recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer()
    }

    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        beginRequest()

        // Rotate long-running requests before the system cuts them off.
        let timer = Timer(timeInterval: 45, repeats: true) { [weak self] _ in
            self?.rotateIfNeeded()
        }
        RunLoop.main.add(timer, forMode: .common)
        rotationTimer = timer
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        rotationTimer?.invalidate()
        rotationTimer = nil
        commitPartial()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
    }

    // MARK: Private

    private func beginRequest() {
        guard let recognizer, recognizer.isAvailable else { return }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request
        utteranceStart = .now
        lastPartial = ""

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.lastPartial = text
                self.onPartial?(text)
                if result.isFinal {
                    self.commit(text)
                    if self.isRunning { self.beginRequest() }
                }
            }
            if error != nil {
                // Recognizer hiccup (silence timeout, service reset). Keep
                // whatever we heard and start over.
                self.commitPartial()
                if self.isRunning { self.beginRequest() }
            }
        }
    }

    /// Commits the current partial and starts a fresh request so a single
    /// stream never runs into the recognizer's duration limit.
    private func rotateIfNeeded() {
        guard isRunning, !lastPartial.isEmpty else { return }
        let request = request
        commitPartial()
        task?.cancel()
        request?.endAudio()
        beginRequest()
    }

    private func commitPartial() {
        guard !lastPartial.isEmpty else { return }
        commit(lastPartial)
    }

    private func commit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lastPartial = ""
        onPartial?("")
        guard !trimmed.isEmpty else { return }
        onFinal?(trimmed, utteranceStart)
        utteranceStart = .now
    }
}
