import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    // Transcription
    @State private var backendURL: String = SettingsStore.backendURL
    @State private var devKey: String = KeychainStore.load(KeychainStore.openAIDevAccount) ?? ""
    @State private var realtimeModel: SettingsStore.RealtimeModel = SettingsStore.realtimeModel
    @State private var language: SettingsStore.TranscriptLanguage = SettingsStore.transcriptLanguage
    @State private var retention: SettingsStore.AudioRetention = SettingsStore.audioRetention
    @State private var diarization: Bool = SettingsStore.diarizationEnabled

    // Intelligence
    @State private var apiKey: String = KeychainStore.loadAPIKey() ?? ""
    @State private var model: ClaudeService.Model = SettingsStore.selectedModel
    @State private var notesLanguage: SettingsStore.NotesLanguage = SettingsStore.notesLanguage

    // Misc
    @State private var autoDetect: Bool = SettingsStore.autoDetectMeetings
    @State private var savedFlash = false

    var body: some View {
        Form {
            Section {
                TextField("Yogurt backend URL", text: $backendURL, prompt: Text("https://api.yogurt.app"))
                    .onSubmit(saveTranscription)
                Text("The app never holds a permanent transcription API key. It asks this backend for short-lived Realtime session credentials. Works with OpenAI or Azure OpenAI — the backend hides the difference.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                SecureField("Development key (dev only)", text: $devKey, prompt: Text("sk-…"))
                    .onSubmit(saveTranscription)
                Text("Fallback for local development without a backend. Stored in the Keychain. Never ship a build that relies on this.")
                    .font(.caption)
                    .foregroundStyle(.orange)

                Picker("Realtime model", selection: $realtimeModel) {
                    ForEach(SettingsStore.RealtimeModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .onChange(of: realtimeModel) { SettingsStore.realtimeModel = realtimeModel }

                Picker("Spoken language", selection: $language) {
                    ForEach(SettingsStore.TranscriptLanguage.allCases) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .onChange(of: language) { SettingsStore.transcriptLanguage = language }
                Text("Audio is transcribed exactly as spoken — never translated. Automatic handles mixed Hebrew and English.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Save Transcription Settings", action: saveTranscription)
                    if savedFlash {
                        Label("Saved", systemImage: "checkmark")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
            } header: {
                Text("Transcription")
            }

            Section {
                Picker("Keep meeting audio", selection: $retention) {
                    ForEach(SettingsStore.AudioRetention.allCases) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .onChange(of: retention) { SettingsStore.audioRetention = retention }

                Toggle("Improve speakers after the meeting", isOn: $diarization)
                    .onChange(of: diarization) { SettingsStore.diarizationEnabled = diarization }
                    .disabled(retention == .never)

                Text(retention == .never
                     ? "Audio is processed in memory only. Post-meeting speaker separation and offline fallback need retained audio."
                     : "Retained audio is encrypted on this Mac (key in the Keychain) and used for speaker separation and for transcribing meetings recorded while offline. Transcript and notes are stored separately, so deleting audio never deletes notes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Audio retention")
            }

            Section {
                SecureField("Anthropic API key", text: $apiKey, prompt: Text("sk-ant-…"))
                    .onSubmit(saveAnthropicKey)
                Button("Save Key", action: saveAnthropicKey)

                Picker("Model", selection: $model) {
                    ForEach(ClaudeService.Model.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .onChange(of: model) { SettingsStore.selectedModel = model }

                Picker("Notes language", selection: $notesLanguage) {
                    ForEach(SettingsStore.NotesLanguage.allCases) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .onChange(of: notesLanguage) { SettingsStore.notesLanguage = notesLanguage }

                Text("Summaries, decisions, and action items are generated from finished transcripts. The transcript itself always stays as spoken.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Notes & memory")
            }

            Section {
                Toggle("Suggest listening when a meeting app opens", isOn: $autoDetect)
                    .onChange(of: autoDetect) {
                        SettingsStore.autoDetectMeetings = autoDetect
                        appState.detection.isEnabled = autoDetect
                    }
                Text("Yogurt watches for Zoom, Teams, Slack, Webex, and FaceTime. It never starts recording on its own, and you're responsible for any participant consent recording requires.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Open Privacy & Security Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } header: {
                Text("Meetings & permissions")
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 640)
    }

    private func saveTranscription() {
        SettingsStore.backendURL = backendURL
        KeychainStore.save(devKey, account: KeychainStore.openAIDevAccount)
        flashSaved()
    }

    private func saveAnthropicKey() {
        KeychainStore.saveAPIKey(apiKey)
        flashSaved()
    }

    private func flashSaved() {
        withAnimation { savedFlash = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { savedFlash = false }
        }
    }
}
