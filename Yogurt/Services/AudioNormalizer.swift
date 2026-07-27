import AVFoundation
import Foundation

/// One normalized audio frame on the meeting's shared monotonic timeline.
struct AudioFrame {
    /// Milliseconds since meeting start (monotonic clock).
    let startMs: Int
    /// 24 kHz, mono, 16-bit little-endian PCM — the format the Realtime
    /// transcription connection expects ("pcm16").
    let data: Data

    var durationMs: Int { data.count / (MeetingClock.bytesPerMs) }
}

/// Shared monotonic clock for a session. Both channels stamp frames against
/// the same reference so transcript segments merge accurately later,
/// independent of wall-clock adjustments.
struct MeetingClock {
    static let sampleRate = 24_000
    static let bytesPerSample = 2
    /// 48 bytes of pcm16 per millisecond at 24 kHz mono.
    static let bytesPerMs = sampleRate * bytesPerSample / 1000

    private let reference: DispatchTime

    init() {
        reference = .now()
    }

    /// Milliseconds elapsed since the clock was created.
    var nowMs: Int {
        Int((DispatchTime.now().uptimeNanoseconds - reference.uptimeNanoseconds) / 1_000_000)
    }
}

/// Converts an arbitrary capture format (mic hardware rate, ScreenCaptureKit
/// output) to 24 kHz mono pcm16 and packages it into ~100 ms frames stamped
/// on the meeting clock.
///
/// Instances are used from a single capture callback queue at a time.
final class AudioNormalizer {
    static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(MeetingClock.sampleRate),
        channels: 1,
        interleaved: true
    )!

    /// Emit frames of roughly this many milliseconds.
    private let frameMs = 100

    private let clock: MeetingClock
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var pending = Data()
    /// Timeline position (ms) of the first byte in `pending`.
    private var pendingStartMs: Int?

    private let onFrame: (AudioFrame) -> Void

    init(clock: MeetingClock, onFrame: @escaping (AudioFrame) -> Void) {
        self.clock = clock
        self.onFrame = onFrame
    }

    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let converted = convert(buffer) else { return }
        if pendingStartMs == nil {
            // Stamp against "now minus what we're holding" so frame times
            // track capture time, not flush time.
            pendingStartMs = clock.nowMs - converted.count / MeetingClock.bytesPerMs
        }
        pending.append(converted)
        flushFullFrames()
    }

    /// Emits whatever is left, regardless of size. Call when capture stops.
    func flush() {
        guard let start = pendingStartMs, !pending.isEmpty else { return }
        onFrame(AudioFrame(startMs: start, data: pending))
        pending = Data()
        pendingStartMs = nil
    }

    // MARK: Private

    private func flushFullFrames() {
        let frameBytes = frameMs * MeetingClock.bytesPerMs
        while pending.count >= frameBytes, let start = pendingStartMs {
            let chunk = pending.prefix(frameBytes)
            onFrame(AudioFrame(startMs: start, data: Data(chunk)))
            pending.removeFirst(frameBytes)
            pendingStartMs = start + frameMs
        }
        if pending.isEmpty { pendingStartMs = nil }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let target = Self.targetFormat

        if buffer.format == target {
            return data(from: buffer)
        }

        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterInputFormat = buffer.format
        }
        guard let converter else { return nil }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            return nil
        }

        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, conversionError == nil else { return nil }
        return data(from: output)
    }

    private func data(from buffer: AVAudioPCMBuffer) -> Data? {
        guard let channelData = buffer.int16ChannelData else { return nil }
        let byteCount = Int(buffer.frameLength) * MeetingClock.bytesPerSample
        guard byteCount > 0 else { return nil }
        return Data(bytes: channelData[0], count: byteCount)
    }
}
