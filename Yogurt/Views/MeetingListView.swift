import SwiftData
import SwiftUI

/// Meetings tab: chronological list on the left, selected meeting on the right.
struct MeetingsSplitView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \Meeting.startedAt, order: .reverse) private var meetings: [Meeting]

    var body: some View {
        HSplitView {
            MeetingList(meetings: meetings)
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
            Group {
                if let meeting = openMeeting {
                    MeetingDetailView(meeting: meeting)
                } else {
                    EmptyState(
                        icon: "waveform",
                        title: "No meeting selected",
                        message: "Pick a meeting on the left, or press ⇧⌘R to start listening to one."
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var openMeeting: Meeting? {
        guard let id = appState.openMeetingID else { return meetings.first }
        return meetings.first { $0.persistentModelID == id }
    }
}

private struct MeetingList: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    let meetings: [Meeting]

    var body: some View {
        @Bindable var appState = appState

        Group {
            if meetings.isEmpty {
                EmptyState(
                    icon: "circle.dashed",
                    title: "Nothing here yet",
                    message: "Yogurt remembers every meeting you record. Start your first with ⇧⌘R."
                )
            } else {
                List(selection: $appState.openMeetingID) {
                    ForEach(groupedByDay, id: \.0) { day, dayMeetings in
                        Section(day) {
                            ForEach(dayMeetings) { meeting in
                                MeetingRow(meeting: meeting)
                                    .tag(meeting.persistentModelID)
                                    .contextMenu {
                                        Button("Delete Meeting", role: .destructive) {
                                            delete(meeting)
                                        }
                                    }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var groupedByDay: [(String, [Meeting])] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.doesRelativeDateFormatting = true
        var order: [String] = []
        var groups: [String: [Meeting]] = [:]
        for meeting in meetings {
            let key = formatter.string(from: meeting.startedAt)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(meeting)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    private func delete(_ meeting: Meeting) {
        if appState.openMeetingID == meeting.persistentModelID {
            appState.openMeetingID = nil
        }
        modelContext.delete(meeting)
        try? modelContext.save()
    }
}

struct MeetingRow: View {
    let meeting: Meeting

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(meeting.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                stateBadge
            }
            HStack(spacing: 6) {
                Text(meeting.startedAt, style: .time)
                    .font(Theme.metaFont())
                    .foregroundStyle(.secondary)
                if let duration = meeting.duration {
                    Text("· \(Int(duration / 60)) min")
                        .font(Theme.metaFont())
                        .foregroundStyle(.tertiary)
                }
                if !meeting.people.isEmpty {
                    Text("· \(meeting.people.count) people")
                        .font(Theme.metaFont())
                        .foregroundStyle(.tertiary)
                }
            }
            if !meeting.tldr.isEmpty {
                Text(meeting.tldr)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var stateBadge: some View {
        switch meeting.processingState {
        case .recording:
            LiveDot()
        case .processing:
            ProgressView().controlSize(.mini)
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.orange)
        case .ready:
            EmptyView()
        }
    }
}
