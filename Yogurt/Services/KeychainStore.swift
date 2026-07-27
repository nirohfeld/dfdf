import Foundation
import Security

/// Thin wrapper over the Keychain for Yogurt's secrets: the Anthropic API
/// key (note generation), the development-only OpenAI key, and per-meeting
/// audio encryption keys.
enum KeychainStore {
    private static let service = "app.yogurt.mac"

    static let anthropicAccount = "anthropic-api-key"
    /// Development fallback only — production builds obtain short-lived
    /// transcription credentials from the Yogurt backend instead.
    static let openAIDevAccount = "openai-dev-key"

    // MARK: Generic string secrets

    static func load(_ account: String) -> String? {
        guard let data = loadData(account),
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty
        else { return nil }
        return value
    }

    @discardableResult
    static func save(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(account)
            return true
        }
        return saveData(Data(trimmed.utf8), account: account)
    }

    // MARK: Generic binary secrets (audio encryption keys)

    static func loadData(_ account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func saveData(_ data: Data, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: Convenience

    static func loadAPIKey() -> String? { load(anthropicAccount) }

    @discardableResult
    static func saveAPIKey(_ key: String) -> Bool { save(key, account: anthropicAccount) }
}
