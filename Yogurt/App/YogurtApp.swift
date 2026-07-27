import SwiftData
import SwiftUI

@main
struct YogurtApp: App {
    @State private var appState = AppState()

    private let container: ModelContainer = {
        let schema = Schema(YogurtSchema.models)
        let configuration = ModelConfiguration(schema: schema)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Could not create the Yogurt data store: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(appState)
                .frame(minWidth: 900, minHeight: 560)
                .task {
                    appState.bootstrap(modelContext: container.mainContext)
                }
        }
        .modelContainer(container)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1080, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button(appState.recorder.isRecording ? "Stop Listening" : "Start Listening") {
                    appState.toggleRecording()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button("Search Everything…") {
                    appState.isCommandPaletteVisible.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(appState)
                .modelContainer(container)
        } label: {
            Image(systemName: appState.recorder.isRecording ? "waveform.circle.fill" : "waveform.circle")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(appState)
        }
    }
}
