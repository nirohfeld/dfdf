import Foundation

/// Supplies short-lived credentials for the transcription pipeline.
///
/// The desktop app never embeds a permanent OpenAI (or Azure) API key.
/// Production flow: ask the Yogurt backend to mint session credentials.
///
/// Backend contract (documented here so the server and app stay in sync):
///
///     POST {backend}/v1/transcription/realtime-credential
///         body: {"channel": "microphone" | "system", "model": "..."}
///         200: {"token": "<ephemeral client secret>", "expires_at": <unix>}
///
///     POST {backend}/v1/transcription/rest-credential
///         body: {"purpose": "diarization"}
///         200: {"token": "<short-lived bearer>", "expires_at": <unix>}
///
/// The same contract works for Azure OpenAI deployments — the backend hides
/// endpoint, deployment name, api-version, and Entra ID auth behind the
/// token it returns.
///
/// A development-only fallback uses a key stored locally in the Keychain,
/// so the app can be exercised without a backend. It is clearly labeled in
/// Settings and should never ship enabled.
struct TranscriptionCredentialProvider {

    enum CredentialError: LocalizedError {
        case notConfigured
        case backendError(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return "Transcription isn't configured. Set the Yogurt backend URL (or a development key) in Settings."
            case .backendError(let message):
                return "Could not get a transcription credential: \(message)"
            }
        }
    }

    /// Bearer token for the Realtime WebSocket connection of one channel.
    func realtimeToken(channel: AudioChannel, model: String) async throws -> String {
        if let token = try await backendToken(
            path: "v1/transcription/realtime-credential",
            body: ["channel": .string(channel.rawValue), "model": .string(model)]
        ) {
            return token
        }
        if let devKey = KeychainStore.load(KeychainStore.openAIDevAccount) {
            return devKey
        }
        throw CredentialError.notConfigured
    }

    /// Bearer token for the REST transcriptions endpoint (diarization,
    /// post-meeting fallback upload).
    func restToken() async throws -> String {
        if let token = try await backendToken(
            path: "v1/transcription/rest-credential",
            body: ["purpose": .string("diarization")]
        ) {
            return token
        }
        if let devKey = KeychainStore.load(KeychainStore.openAIDevAccount) {
            return devKey
        }
        throw CredentialError.notConfigured
    }

    var isConfigured: Bool {
        !SettingsStore.backendURL.isEmpty
            || KeychainStore.load(KeychainStore.openAIDevAccount) != nil
    }

    // MARK: Backend call

    private func backendToken(path: String, body: [String: JSONValue]) async throws -> String? {
        let base = SettingsStore.backendURL
        guard !base.isEmpty, let url = URL(string: base)?.appendingPathComponent(path) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(JSONValue.object(body))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CredentialError.backendError("no response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw CredentialError.backendError("HTTP \(http.statusCode)")
        }
        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: data),
              let token = payload["token"]?.stringValue, !token.isEmpty
        else {
            throw CredentialError.backendError("malformed credential response")
        }
        return token
    }
}
