import CryptoKit
import Foundation

/// Local audio persistence for one meeting.
///
/// Two responsibilities, per channel:
///
/// 1. **Replay buffer** — a bounded in-memory ring of recent frames so that
///    audio streamed while the Realtime connection was down can be replayed
///    after reconnecting. A network interruption delays transcription; it
///    never loses the meeting.
/// 2. **Retained audio** — optionally, every frame appended to an
///    AES.GCM-encrypted file on disk (key in the Keychain, one per meeting)
///    so post-meeting diarization and upload-fallback transcription are
///    possible. Deleted according to the user's retention preference.
final class MeetingAudioStore {

    private final class ChannelBuffer {
        /// Ring of recent frames for replay (bounded by `maxRingMs`).
        var ring: [AudioFrame] = []
        var fileHandle: FileHandle?
        var fileURL: URL?
    }

    /// Keep at most 10 minutes per channel in memory for replay.
    private let maxRingMs = 10 * 60 * 1000

    private let meetingID: UUID
    private let retainToDisk: Bool
    private var channels: [AudioChannel: ChannelBuffer] = [
        .microphone: ChannelBuffer(),
        .system: ChannelBuffer(),
    ]
    private var key: SymmetricKey?
    private let queue = DispatchQueue(label: "app.yogurt.audio-store")

    init(meetingID: UUID, retainToDisk: Bool) {
        self.meetingID = meetingID
        self.retainToDisk = retainToDisk
        if retainToDisk {
            let key = SymmetricKey(size: .bits256)
            self.key = key
            KeychainStore.saveData(
                key.withUnsafeBytes { Data($0) },
                account: Self.keyAccount(for: meetingID)
            )
            for (channel, buffer) in channels {
                let url = Self.audioURL(meetingID: meetingID, channel: channel)
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                FileManager.default.createFile(atPath: url.path, contents: nil)
                buffer.fileURL = url
                buffer.fileHandle = try? FileHandle(forWritingTo: url)
            }
        }
    }

    // MARK: Append / replay

    func append(_ frame: AudioFrame, channel: AudioChannel) {
        queue.async { [self] in
            guard let buffer = channels[channel] else { return }
            buffer.ring.append(frame)
            trimRing(buffer)
            if let handle = buffer.fileHandle, let key {
                Self.writeEncryptedFrame(frame, to: handle, key: key)
            }
        }
    }

    /// Frames at or after `fromMs`, used to replay audio the transcription
    /// connection never acknowledged with a completed segment.
    func replayFrames(channel: AudioChannel, fromMs: Int) -> [AudioFrame] {
        queue.sync {
            channels[channel]?.ring.filter { $0.startMs + $0.durationMs > fromMs } ?? []
        }
    }

    private func trimRing(_ buffer: ChannelBuffer) {
        guard let newest = buffer.ring.last else { return }
        let cutoff = newest.startMs - maxRingMs
        if let firstKept = buffer.ring.firstIndex(where: { $0.startMs >= cutoff }), firstKept > 0 {
            buffer.ring.removeFirst(firstKept)
        }
    }

    // MARK: Reading retained audio

    /// Decrypts the retained audio for a channel into raw pcm16 (24 kHz mono).
    func retainedPCM(channel: AudioChannel) -> Data? {
        queue.sync {
            guard let buffer = channels[channel], let url = buffer.fileURL, let key else { return nil }
            try? buffer.fileHandle?.synchronize()
            guard let sealed = try? Data(contentsOf: url), !sealed.isEmpty else { return nil }
            return Self.decryptFrames(sealed, key: key)
        }
    }

    /// Wraps retained PCM in a WAV container for the transcription upload.
    func retainedWAV(channel: AudioChannel) -> Data? {
        guard let pcm = retainedPCM(channel: channel) else { return nil }
        return Self.wavFile(fromPCM16: pcm, sampleRate: MeetingClock.sampleRate)
    }

    func close() {
        queue.sync {
            for buffer in channels.values {
                try? buffer.fileHandle?.close()
                buffer.fileHandle = nil
            }
        }
    }

    /// Removes retained audio and its encryption key.
    func deleteRetainedAudio() {
        close()
        for channel in [AudioChannel.microphone, .system] {
            try? FileManager.default.removeItem(
                at: Self.audioURL(meetingID: meetingID, channel: channel)
            )
        }
        KeychainStore.delete(Self.keyAccount(for: meetingID))
    }

    // MARK: Housekeeping

    /// Deletes retained audio older than the retention window. Run at launch.
    static func purgeExpired(olderThanDays days: Int = 7) {
        let directory = baseDirectory()
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let cutoff = Date.now.addingTimeInterval(-Double(days) * 86_400)
        for url in entries {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func deleteRetainedAudio(meetingID: UUID) {
        for channel in [AudioChannel.microphone, .system] {
            try? FileManager.default.removeItem(at: audioURL(meetingID: meetingID, channel: channel))
        }
        KeychainStore.delete(keyAccount(for: meetingID))
    }

    // MARK: Paths & keys

    private static func baseDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Yogurt/Audio", isDirectory: true)
    }

    private static func audioURL(meetingID: UUID, channel: AudioChannel) -> URL {
        baseDirectory().appendingPathComponent("\(meetingID.uuidString)-\(channel.rawValue).enc")
    }

    private static func keyAccount(for meetingID: UUID) -> String {
        "audio-key-\(meetingID.uuidString)"
    }

    // MARK: Encryption

    /// File format: repeated [UInt32 little-endian length][AES.GCM combined box].
    private static func writeEncryptedFrame(_ frame: AudioFrame, to handle: FileHandle, key: SymmetricKey) {
        guard let sealed = try? AES.GCM.seal(frame.data, using: key).combined else { return }
        var length = UInt32(sealed.count).littleEndian
        var record = Data(bytes: &length, count: 4)
        record.append(sealed)
        try? handle.write(contentsOf: record)
    }

    private static func decryptFrames(_ data: Data, key: SymmetricKey) -> Data {
        var pcm = Data()
        var offset = data.startIndex
        while offset + 4 <= data.endIndex {
            let length = data[offset..<offset + 4].withUnsafeBytes {
                UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
            }
            offset += 4
            let end = offset + Int(length)
            guard end <= data.endIndex else { break }
            if let box = try? AES.GCM.SealedBox(combined: data[offset..<end]),
               let plain = try? AES.GCM.open(box, using: key) {
                pcm.append(plain)
            }
            offset = end
        }
        return pcm
    }

    // MARK: WAV

    static func wavFile(fromPCM16 pcm: Data, sampleRate: Int) -> Data {
        var data = Data()
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(channels) * Int(bitsPerSample) / 8)
        let blockAlign = UInt16(channels * bitsPerSample / 8)

        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + pcm.count))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(16)
        append16(1) // PCM
        append16(channels)
        append(UInt32(sampleRate))
        append(byteRate)
        append16(blockAlign)
        append16(bitsPerSample)
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(pcm.count))
        data.append(pcm)
        return data
    }
}
