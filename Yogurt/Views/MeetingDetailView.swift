import SwiftData
import SwiftUI

struct MeetingDetailView: View {
    @Environment(AppState.self) private var appState
    let meeting: Meeting

    private enum Tab: String, CaseIterable {
        case notes = "Notes"
        case transcript = "Transcript"
    }

    @State private var tab: Tab = .notes

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            if meeting.processingState == .recording {
                LiveTranscriptView(meeting: meeting)
            } else {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .padding(Theme.Space.l)

                switch tab {
                case .notes:
                    NotesTab(meeting: meeting)
                case .transcript:
                    TranscriptTab(meeting: meeting)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(meeting.title)
                .font(Theme.titleFont())
            HStack(spacing: Theme.Space.s) {
                Text(meeting.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(Theme.metaFont())
                    .foregroundStyle(.secondary)
                if let duration = meeting.duration {
                    Pill(text: "\(Int(duration / 60)) min", icon: "clock")
                }
                if let app = meeting.sourceApp {
                    Pill(text: app, icon: "video")
                }
                ForEach(meeting.projects, id: \.normalizedName) { project in
                    Pill(text: project.name, icon: "square.stack.3d.up", tint: Theme.accent)
                }
                Spacer()
                if !meeting.people.isEmpty {
                    HStack(spacing: -6) {
                        ForEach(meeting.people.prefix(5), id: \.normalizedName) { person in
                            InitialsAvatar(name: person.name, size: 24)
                                .help(person.name)
                        }
                    }
                }
            }
        }
        .padding(Theme.Space.l)
    }
}

// MARK: - Notes

private struct NotesTab: View {
    @Environment(AppState.self) private var appState
    let meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                switch meeting.processingState {
                case .processing:
                    HStack(spacing: Theme.Space.s) {
                        ProgressView().controlSize(.small)
                        Text("Yogurt is turning this meeting into memory…")
                            .foregroundStyle(.secondary)
                    }
                    .padding(Theme.Space.l)

                case .failed:
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        Label("Summarizing failed", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        if let error = appState.recorder.lastError {
                            Text(error).font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Try Again") {
                            appState.recorder.reprocess(meeting)
                        }
                    }
                    .padding(Theme.Space.l)
                    .yogurtCard()

                default:
                    if meeting.hasSummary {
                        summary
                    } else {
                        Text("No summary for this meeting.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !meeting.actionItems.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "Action items", icon: "checkmark.circle")
                        ForEach(meeting.actionItems.sorted { $0.createdAt < $1.createdAt }, id: \.title) { item in
                            ActionItemRow(item: item, showMeeting: false)
                        }
                    }
                }

                if !meeting.decisions.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "Decisions", icon: "arrow.triangle.branch")
                        ForEach(meeting.decisions, id: \.text) { decision in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(decision.text).font(Theme.bodyFont())
                                if !decision.context.isEmpty {
                                    Text(decision.context)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(Theme.Space.m)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .yogurtCard()
                        }
                    }
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    @ViewBuilder
    private var summary: some View {
        if !meeting.tldr.isEmpty {
            Text(meeting.tldr)
                .font(.system(.body).weight(.medium))
                .lineSpacing(3)
                .padding(Theme.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accent.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
        }
        if !meeting.summaryMarkdown.isEmpty {
            MarkdownText(meeting.summaryMarkdown)
        }
    }
}

/// Lightweight Markdown rendering: headings get section styling, everything
/// else flows through AttributedString's Markdown parser line by line.
struct MarkdownText: View {
    let markdown: String

    init(_ markdown: String) { self.markdown = markdown }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("## ") {
                    Text(line.dropFirst(3))
                        .font(Theme.sectionFont())
                        .foregroundStyle(.secondary)
                        .padding(.top, Theme.Space.m)
                } else if line.hasPrefix("# ") {
                    Text(line.dropFirst(2))
                        .font(.headline)
                        .padding(.top, Theme.Space.m)
                } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(attributed(line))
                        .font(Theme.bodyFont())
                        .lineSpacing(3)
                }
            }
        }
    }

    private func attributed(_ line: String) -> AttributedString {
        (try? AttributedString(
            markdown: line,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(line)
    }
}

// MARK: - Transcript

private struct TranscriptTab: View {
    let meeting: Meeting

    var body: some View {
        let segments = meeting.sortedSegments
        Group {
            if segments.isEmpty {
                EmptyState(
                    icon: "text.quote",
                    title: "No transcript",
                    message: "Nothing was captured during this meeting."
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            TranscriptRow(segment: segment)
                        }
                    }
                    .padding(Theme.Space.l)
                    .frame(maxWidth: 720, alignment: .leading)
                }
            }
        }
    }
}

struct TranscriptRow: View {
    let segment: TranscriptSegment

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Text(segment.timestamp, style: .time)
                .font(Theme.monoTime())
                .foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(segment.speaker)
                    .font(Theme.metaFont())
                    .foregroundStyle(segment.isMe ? Theme.accent : .secondary)
                Text(segment.text)
                    .font(Theme.bodyFont())
                    .lineSpacing(2)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - Live transcript

/// Shown in the detail pane while this meeting is actively being recorded.
struct LiveTranscriptView: View {
    @Environment(AppState.self) private var appState
    let meeting: Meeting

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(Array(meeting.sortedSegments.enumerated()), id: \.offset) { _, segment in
                        TranscriptRow(segment: segment)
                    }

                    if !appState.recorder.systemPartial.isEmpty {
                        PartialRow(speaker: "Them", text: appState.recorder.systemPartial)
                    }
                    if !appState.recorder.micPartial.isEmpty {
                        PartialRow(speaker: "You", text: appState.recorder.micPartial)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(Theme.Space.l)
                .frame(maxWidth: 720, alignment: .leading)
            }
            .onChange(of: meeting.segments.count) {
                withAnimation { proxy.scrollTo("bottom") }
            }
        }
    }
}

private struct PartialRow: View {
    let speaker: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Text("now")
                .font(Theme.monoTime())
                .foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(speaker)
                    .font(Theme.metaFont())
                    .foregroundStyle(.tertiary)
                Text(text)
                    .font(Theme.bodyFont())
                    .foregroundStyle(.secondary)
            }
        }
    }
}
