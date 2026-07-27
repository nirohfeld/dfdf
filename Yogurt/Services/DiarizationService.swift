import Foundation

/// Post-meeting speaker correction.
///
/// The live Realtime transcript is fast but can't name remote speakers —
/// during the call, everything on the system channel is "Speaker 1". After
/// the meeting, the retained system-audio recording is transcribed again
/// with `gpt-4o-transcribe-diarize` (`response_format=diarized_json`), which
/// returns speaker-labelled segments. Those replace the rough system-channel
/// segments while preserving the meeting timeline; microphone segments
/// ("You") are never touched. Timestamps stay on the meeting clock.
struct DiarizationService {

    private static let endpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    private static let model = "gpt-4o-transcribe-diarize"
    /// The transcriptions endpoint caps uploads (~25 MB). 24 kHz mono pcm16
    /// is 2.88 MB/min, so chunk long recordings at 8 minutes and offset the
    /// returned timestamps per chunk.
    private static let chunkSeconds = 480

    struct DiarizedSegment {
        let speakerLabel: String
        let text: String
        let startMs: Int
        let endMs: Int
    }

    enum DiarizationError: LocalizedError {
        case httpError(status: Int, message: String)
        case badResponse

        var errorDescription: String? {
            switch self {
            case .httpError(let status, let message):
                return "Diarization failed (\(status)): \(message)"
            case .badResponse:
                return "Could not parse the diarization response."
            }
        }
    }

    let credentials: TranscriptionCredentialProvider

    /// Diarizes retained system-channel PCM. Speaker labels are normalized
    /// to "Speaker 1", "Speaker 2", … in order of first appearance.
    func diarize(systemPCM: Data) async throws -> [DiarizedSegment] {
        let token = try await credentials.restToken()

        var results: [DiarizedSegment] = []
        var labelMap: [String: String] = [:]

        let chunkBytes = Self.chunkSeconds * MeetingClock.sampleRate * MeetingClock.bytesPerSample
        var offset = 0
        while offset < systemPCM.count {
            let end = min(offset + chunkBytes, systemPCM.count)
            let chunk = systemPCM.subdata(in: offset..<end)
            let offsetMs = offset / MeetingClock.bytesPerMs
            let wav = MeetingAudioStore.wavFile(fromPCM16: chunk, sampleRate: MeetingClock.sampleRate)

            let segments = try await transcribeChunk(wav: wav, token: token)
            for segment in segments {
                let normalized = normalizedLabel(for: segment.speakerLabel, map: &labelMap)
                results.append(DiarizedSegment(
                    speakerLabel: normalized,
                    text: segment.text,
                    startMs: segment.startMs + offsetMs,
                    endMs: segment.endMs + offsetMs
                ))
            }
            offset = end
        }
        return results
    }

    /// Plain (non-diarized) transcription of retained audio — the
    /// post-meeting upload fallback for meetings recorded while offline.
    /// Returns concatenated text; the bounded-file endpoint gives no usable
    /// timestamps for this model, so the caller stores one segment.
    func transcribeWhole(pcm: Data) async throws -> String {
        let token = try await credentials.restToken()
        var parts: [String] = []
        let chunkBytes = Self.chunkSeconds * MeetingClock.sampleRate * MeetingClock.bytesPerSample
        var offset = 0
        while offset < pcm.count {
            let end = min(offset + chunkBytes, pcm.count)
            let wav = MeetingAudioStore.wavFile(
                fromPCM16: pcm.subdata(in: offset..<end),
                sampleRate: MeetingClock.sampleRate
            )
            let payload = try await upload(
                wav: wav, token: token,
                model: SettingsStore.realtimeModel.rawValue,
                responseFormat: "json"
            )
            if let text = payload["text"]?.stringValue {
                parts.append(text)
            }
            offset = end
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    // MARK: Chunk upload

    private func transcribeChunk(wav: Data, token: String) async throws -> [DiarizedSegment] {
        let payload = try await upload(
            wav: wav, token: token, model: Self.model, responseFormat: "diarized_json"
        )
        guard let segments = payload["segments"]?.arrayValue else {
            throw DiarizationError.badResponse
        }

        return segments.compactMap { segment in
            guard let text = segment["text"]?.stringValue,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty
            else { return nil }
            let speaker = segment["speaker"]?.stringValue ?? "?"
            let start = seconds(segment["start"]) ?? 0
            let end = seconds(segment["end"]) ?? start
            return DiarizedSegment(
                speakerLabel: speaker,
                text: text,
                startMs: Int(start * 1000),
                endMs: Int(end * 1000)
            )
        }
    }

    private func upload(
        wav: Data, token: String, model: String, responseFormat: String
    ) async throws -> JSONValue {
        let boundary = "yogurt-\(UUID().uuidString)"
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        field("response_format", responseFormat)
        if let language = SettingsStore.transcriptLanguage.code {
            field("language", language)
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8
        ))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw DiarizationError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let payload = try? JSONDecoder().decode(JSONValue.self, from: data)
            let message = payload?["error"]?["message"]?.stringValue ?? "unknown error"
            throw DiarizationError.httpError(status: http.statusCode, message: message)
        }

        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw DiarizationError.badResponse
        }
        return payload
    }

    private func seconds(_ value: JSONValue?) -> Double? {
        switch value {
        case .number(let double): return double
        case .int(let int): return Double(int)
        default: return nil
        }
    }

    private func normalizedLabel(for raw: String, map: inout [String: String]) -> String {
        if let existing = map[raw] { return existing }
        let label = "Speaker \(map.count + 1)"
        map[raw] = label
        return label
    }
}
