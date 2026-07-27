import SwiftData
import SwiftUI

/// The landing surface: open commitments and the most recent meetings.
struct TodayView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \Meeting.startedAt, order: .reverse) private var meetings: [Meeting]
    @Query(sort: \ActionItem.createdAt, order: .reverse) private var actionItems: [ActionItem]

    private var openItems: [ActionItem] { actionItems.filter { !$0.isDone } }
    private var recentMeetings: [Meeting] { Array(meetings.prefix(6)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                greeting

                if meetings.isEmpty {
                    FirstRunCard()
                } else {
                    if !openItems.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            SectionHeader(title: "Open commitments", icon: "checkmark.circle")
                            ForEach(openItems.prefix(12), id: \.createdAt) { item in
                                ActionItemRow(item: item, showMeeting: true)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "Recent meetings", icon: "waveform")
                        ForEach(recentMeetings) { meeting in
                            Button {
                                appState.open(meeting: meeting)
                            } label: {
                                RecentMeetingCard(meeting: meeting)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(Theme.Space.xl)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greetingText)
                .font(Theme.titleFont())
            Text(Date.now.formatted(date: .complete, time: .omitted))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: .now)
        switch hour {
        case ..<12: return "Good morning"
        case ..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

// MARK: - Action item row

struct ActionItemRow: View {
    @Environment(\.modelContext) private var modelContext
    let item: ActionItem
    let showMeeting: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Button {
                item.isDone.toggle()
                item.status = item.isDone ? "done" : "proposed"
                try? modelContext.save()
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(item.isDone ? Theme.accent : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Theme.bodyFont())
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? .secondary : .primary)
                HStack(spacing: 6) {
                    if let owner = item.owner {
                        Pill(text: owner.name, icon: "person")
                    }
                    if !item.due.isEmpty {
                        Pill(text: item.due, icon: "calendar", tint: Theme.accent)
                    } else if !item.deadline.isEmpty {
                        Pill(text: item.deadline, icon: "calendar", tint: Theme.accent)
                    }
                    if item.confidence < 0.7 {
                        Pill(text: "unsure", icon: "questionmark", tint: .orange)
                            .help("Yogurt wasn't certain about this one — check the transcript (\(item.evidence)).")
                    }
                    if showMeeting, let meeting = item.meeting {
                        Text(meeting.title)
                            .font(Theme.metaFont())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
        }
        .padding(Theme.Space.m)
        .yogurtCard()
    }
}

// MARK: - Recent meeting card

private struct RecentMeetingCard: View {
    let meeting: Meeting

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text(meeting.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(meeting.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.metaFont())
                    .foregroundStyle(.tertiary)
            }
            if !meeting.tldr.isEmpty {
                Text(meeting.tldr)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yogurtCard()
    }
}

// MARK: - First run

private struct FirstRunCard: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accent)

            Text("Meetings are temporary.\nMemory is permanent.")
                .font(.title3.weight(.semibold))

            Text("""
            Yogurt listens alongside you — it never joins the call. Join your \
            next meeting in Zoom, Meet, Teams, or anywhere else, press Listen, \
            and Yogurt will transcribe it live (Hebrew, English, or both), \
            summarize what mattered, and remember the people, projects, and \
            promises forever.
            """)
            .font(.body)
            .foregroundStyle(.secondary)
            .lineSpacing(3)

            HStack(spacing: Theme.Space.m) {
                Button {
                    appState.toggleRecording()
                } label: {
                    Label("Start Listening", systemImage: "waveform")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)

                if !TranscriptionCredentialProvider().isConfigured || KeychainStore.loadAPIKey() == nil {
                    SettingsLink {
                        Text("Finish setup in Settings first")
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .padding(Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yogurtCard()
    }
}
