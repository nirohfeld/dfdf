import Combine
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            detail
        }
        .overlay {
            if appState.isCommandPaletteVisible {
                CommandPaletteView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if appState.recorder.isRecording {
                LiveSessionBar()
            } else if appState.recorder.status == .processing {
                ProcessingBar()
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                RecordButton()
            }
        }
        .alert("Before Yogurt listens", isPresented: $appState.showConsentPrompt) {
            Button("I understand — start listening") {
                appState.acknowledgeConsentAndStart()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Yogurt records your microphone and system audio during meetings. Depending on where you and the other participants are, you may be required to get their consent before recording. You are responsible for obtaining any required consent.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch appState.sidebarSelection {
        case .today:
            TodayView()
        case .meetings:
            MeetingsSplitView()
        case .people:
            PeopleView()
        case .companies:
            CompaniesView()
        case .projects:
            ProjectsView()
        }
    }
}

// MARK: - Record button

/// The one loud control in the app: start or stop listening.
struct RecordButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Button {
            appState.toggleRecording()
        } label: {
            if appState.recorder.isRecording {
                Label("Stop", systemImage: "stop.fill")
                    .foregroundStyle(Theme.live)
            } else if appState.recorder.status == .processing {
                Label("Summarizing…", systemImage: "sparkles")
                    .foregroundStyle(.secondary)
            } else {
                Label("Listen", systemImage: "waveform")
            }
        }
        .help(appState.recorder.isRecording
              ? "Stop the session and summarize (⇧⌘R)"
              : "Start listening to this meeting (⇧⌘R)")
        .disabled(appState.recorder.status == .processing)
    }
}

// MARK: - Live session bar

/// Slim, calm status strip pinned to the bottom while recording.
struct LiveSessionBar: View {
    @Environment(AppState.self) private var appState
    @State private var now = Date.now

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            LiveDot()
            Text("Listening")
                .font(Theme.sectionFont())
            Text(elapsedText)
                .font(Theme.monoTime())
                .foregroundStyle(.secondary)

            connectionChip

            if let app = appState.recorder.currentMeeting?.sourceApp {
                Pill(text: app, icon: "video")
            }

            Spacer()

            Text(latestPartial)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)

            Button("Stop") {
                appState.toggleRecording()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.live)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .onReceive(ticker) { now = $0 }
    }

    /// Visible connection state: Live, Reconnecting, or Processing locally.
    /// A network interruption delays transcription; it never loses audio.
    @ViewBuilder
    private var connectionChip: some View {
        switch appState.recorder.connectionStatus {
        case .live:
            Pill(text: "Live", icon: "dot.radiowaves.left.and.right", tint: .green)
        case .reconnecting:
            Pill(text: "Reconnecting", icon: "arrow.triangle.2.circlepath", tint: .orange)
        case .processingLocally:
            Pill(text: "Processing locally", icon: "internaldrive", tint: .secondary)
        }
    }

    private var elapsedText: String {
        let seconds = Int(appState.recorder.elapsed)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var latestPartial: String {
        let system = appState.recorder.systemPartial
        let mic = appState.recorder.micPartial
        if !system.isEmpty { return "Speaker 1: \(system)" }
        if !mic.isEmpty { return "You: \(mic)" }
        return ""
    }
}

/// Slim strip shown while the post-meeting pipeline runs (finishing
/// transcription, diarization, notes).
struct ProcessingBar: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            ProgressView().controlSize(.small)
            Text(appState.recorder.processingStep.isEmpty
                 ? "Processing your last meeting…"
                 : appState.recorder.processingStep)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
