import SwiftData
import SwiftUI

/// The menu bar popover — Yogurt's always-available surface. Start or stop a
/// session, glance at the live state, jump to the last meeting.
struct MenuBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \Meeting.startedAt, order: .reverse) private var meetings: [Meeting]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            header

            if appState.recorder.isRecording {
                recordingState
            } else if appState.recorder.status == .processing {
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Summarizing your last meeting…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                idleState
            }

            Divider()

            if let latest = meetings.first, !appState.recorder.isRecording {
                Button {
                    appState.open(meeting: latest)
                    openMainWindow()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last meeting").font(Theme.metaFont()).foregroundStyle(.tertiary)
                        Text(latest.title).font(.callout).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
            }

            HStack {
                Button("Open Yogurt") { openMainWindow() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                Spacer()
                SettingsLink { Text("Settings") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .padding(Theme.Space.l)
        .frame(width: 300)
    }

    private var header: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "waveform.circle.fill")
                .foregroundStyle(Theme.accent)
            Text("Yogurt").font(.headline)
            Spacer()
            if appState.recorder.isRecording { LiveDot() }
        }
    }

    private var recordingState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(appState.recorder.currentMeeting?.title ?? "Listening…")
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Button {
                appState.toggleRecording()
            } label: {
                Label("Stop & Summarize", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.live)
        }
    }

    private var idleState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let app = appState.detection.detectedApp {
                Text("\(app) is open — in a meeting?")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button {
                appState.toggleRecording()
            } label: {
                Label("Start Listening", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
