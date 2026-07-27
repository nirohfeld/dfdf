import Foundation

/// Direct HTTPS client for the Anthropic Messages API.
///
/// Yogurt talks to `POST /v1/messages` with no SDK. Requests use structured
/// outputs (`output_config.format` with a JSON schema) so extraction results
/// are guaranteed-parseable JSON.
struct ClaudeService {

    enum ClaudeError: LocalizedError {
        case missingAPIKey
        case httpError(status: Int, message: String)
        case refused(explanation: String?)
        case emptyResponse
        case badResponse

        var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "No Anthropic API key set. Add one in Yogurt → Settings."
            case .httpError(let status, let message):
                return "Claude API error (\(status)): \(message)"
            case .refused(let explanation):
                return "Claude declined to process this transcript." + (explanation.map { " \($0)" } ?? "")
            case .emptyResponse:
                return "Claude returned an empty response."
            case .badResponse:
                return "Could not parse the Claude API response."
            }
        }
    }

    /// Models the user can choose in Settings. IDs are exact API model IDs.
    enum Model: String, CaseIterable, Identifiable {
        case opus = "claude-opus-5"
        case sonnet = "claude-sonnet-5"
        case haiku = "claude-haiku-4-5"

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .opus: return "Claude Opus 5 (recommended)"
            case .sonnet: return "Claude Sonnet 5"
            case .haiku: return "Claude Haiku 4.5"
            }
        }
    }

    static let defaultModel = Model.opus

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let apiVersion = "2023-06-01"

    var model: Model = ClaudeService.defaultModel

    /// Sends one Messages API request and returns the text of the first text
    /// block. When `schema` is provided, structured outputs guarantee that
    /// text is valid JSON matching the schema.
    func complete(
        system: String,
        user: String,
        schema: JSONValue? = nil,
        maxTokens: Int = 16000
    ) async throws -> String {
        guard let apiKey = KeychainStore.loadAPIKey() else {
            throw ClaudeError.missingAPIKey
        }

        var body: [String: JSONValue] = [
            "model": .string(model.rawValue),
            "max_tokens": .int(maxTokens),
            "system": .string(system),
            "messages": .array([
                .object([
                    "role": .string("user"),
                    "content": .string(user),
                ])
            ]),
        ]

        var outputConfig: [String: JSONValue] = ["effort": .string("high")]
        if let schema {
            outputConfig["format"] = .object([
                "type": .string("json_schema"),
                "schema": schema,
            ])
        }
        body["output_config"] = .object(outputConfig)

        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONEncoder().encode(JSONValue.object(body))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClaudeError.badResponse }

        guard (200..<300).contains(http.statusCode) else {
            let message = Self.errorMessage(from: data) ?? "unknown error"
            throw ClaudeError.httpError(status: http.statusCode, message: message)
        }

        let payload = try JSONDecoder().decode(JSONValue.self, from: data)

        // Safety classifiers can decline with a 200 + stop_reason "refusal";
        // check before reading content.
        if payload["stop_reason"]?.stringValue == "refusal" {
            let explanation = payload["stop_details"]?["explanation"]?.stringValue
            throw ClaudeError.refused(explanation: explanation)
        }

        guard let blocks = payload["content"]?.arrayValue else { throw ClaudeError.badResponse }
        for block in blocks where block["type"]?.stringValue == "text" {
            if let text = block["text"]?.stringValue, !text.isEmpty {
                return text
            }
        }
        throw ClaudeError.emptyResponse
    }

    private static func errorMessage(from data: Data) -> String? {
        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        return payload["error"]?["message"]?.stringValue
    }
}
