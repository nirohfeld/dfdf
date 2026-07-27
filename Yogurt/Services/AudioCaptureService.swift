import AVFoundation
import Foundation
import ScreenCaptureKit

/// One of the two audio streams Yogurt listens to during a meeting.
enum AudioSource: String {
    /// The user's microphone → attributed to "You".
    case microphone
    /// System audio (the other participants) → attributed to "Them".
    case system
}

// MARK: - Microphone

/// Captures the default input device with AVAudioEngine and hands PCM
/// buffers to the transcriber.
final class MicrophoneCapture {
    private let engine = AVAudioEngine()
    private var isRunning = false

    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        guard !isRunning else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            onBuffer(buffer)
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }
}

// MARK: - System audio

/// Captures system audio output via ScreenCaptureKit.
///
/// This is how Yogurt hears the *other* side of a call without joining it as
/// a bot: macOS lets us tap the mixed system output (Screen Recording
/// permission required). Video is configured to the minimum the API allows
/// and discarded — only audio buffers are forwarded.
final class SystemAudioCapture: NSObject, SCStreamDelegate, SCStreamOutput {
    private var stream: SCStream?
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private let sampleQueue = DispatchQueue(label: "app.yogurt.system-audio")

    func start(onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        guard stream == nil else { return }
        self.onBuffer = onBuffer

        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false
        )
        guard let display = content.displays.first else {
            throw NSError(
                domain: "app.yogurt", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No display available for system audio capture."]
            )
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 1
        // We only want audio; keep the mandatory video leg as cheap as possible.
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        onBuffer = nil
        try? await stream.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio,
              sampleBuffer.isValid,
              let pcm = Self.pcmBuffer(from: sampleBuffer)
        else { return }
        onBuffer?(pcm)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.stream = nil
    }

    private static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
              let format = AVAudioFormat(streamDescription: asbd)
        else { return nil }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)
        else { return nil }
        pcm.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcm.mutableAudioBufferList
        )
        return status == noErr ? pcm : nil
    }
}
