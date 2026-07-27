import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var apiKey: String = KeychainStore.loadAPIKey() ?? ""
    @State private var model: ClaudeService.Model = SettingsStore.selectedModel
    @State private var autoDetect: Bool = SettingsStore.autoDetectMeetings
    @State private var savedFlash = false

    var body: some View {
        Form {
            Section {
                SecureField("Anthropic API key", text: $apiKey, prompt: Text("sk-ant-…"))
                    .onSubmit(saveKey)
                HStack {
                    Button("Save Key", action: saveKey)
                    if savedFlash {
                        Label("Saved", systemImage: "checkmark")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }
                }
                Text("Stored in your Mac's Keychain. Used only to summarize meetings after they end — audio and transcripts never leave this Mac otherwise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Intelligence")
            }

            Section {
                Picker("Model", selection: $model) {
                    ForEach(ClaudeService.Model.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .onChange(of: model) { SettingsStore.selectedModel = model }
            }

            Section {
                Toggle("Suggest listening when a meeting app opens", isOn: $autoDetect)
                    .onChange(of: autoDetect) {
                        SettingsStore.autoDetectMeetings = autoDetect
                        appState.detection.isEnabled = autoDetect
                    }
                Text("Yogurt watches for Zoom, Teams, Slack, Webex, and FaceTime. It never starts recording on its own.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Meetings")
            }

            Section {
                LabeledContent("Microphone & Speech") {
                    Text("Requested when you first press Listen")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("System audio") {
                    Text("Needs Screen Recording permission")
                        .foregroundStyle(.secondary)
                }
                Button("Open Privacy & Security Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } header: {
                Text("Permissions")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 460)
    }

    private func saveKey() {
        KeychainStore.saveAPIKey(apiKey)
        withAnimation { savedFlash = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { savedFlash = false }
        }
    }
}
