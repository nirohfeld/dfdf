import SwiftUI

struct Sidebar: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        List(selection: $appState.sidebarSelection) {
            Section {
                ForEach([SidebarItem.today, .meetings]) { item in
                    Label(item.title, systemImage: item.icon)
                        .tag(item)
                }
            }
            Section("Memory") {
                ForEach([SidebarItem.people, .companies, .projects]) { item in
                    Label(item.title, systemImage: item.icon)
                        .tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            if appState.detection.shouldNudge, !appState.recorder.isRecording {
                MeetingNudge()
                    .padding(Theme.Space.m)
            }
        }
    }
}

/// Quiet suggestion shown when a conferencing app is running but Yogurt
/// isn't listening yet.
struct MeetingNudge: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 6) {
                Image(systemName: "video.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Text("\(appState.detection.detectedApp ?? "A meeting") is open")
                    .font(Theme.metaFont())
            }
            HStack(spacing: Theme.Space.s) {
                Button("Listen") {
                    appState.toggleRecording()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)

                Button("Not now") {
                    appState.detection.dismissNudge()
                }
                .controlSize(.small)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yogurtCard()
    }
}
