import Foundation

/// Non-secret preferences, backed by UserDefaults. The API key itself lives
/// in the Keychain (`KeychainStore`).
enum SettingsStore {
    private static let modelKey = "yogurt.model"
    private static let autoDetectKey = "yogurt.autoDetect"

    static var selectedModel: ClaudeService.Model {
        get {
            guard let raw = UserDefaults.standard.string(forKey: modelKey),
                  let model = ClaudeService.Model(rawValue: raw)
            else { return ClaudeService.defaultModel }
            return model
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey) }
    }

    static var autoDetectMeetings: Bool {
        get {
            if UserDefaults.standard.object(forKey: autoDetectKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: autoDetectKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoDetectKey) }
    }
}
