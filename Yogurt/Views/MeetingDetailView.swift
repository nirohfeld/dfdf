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
    @Environment(\.modelContext) private var modelContext
    let meeting: Meeting

    @State private var isEditing = false
    @State private var draftTitle = ""
    @State private var draftTLDR = ""
    @State private var draftNotes = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                switch meeting.processingState {
                case .processing:
                    HStack(spacing: Theme.Space.s) {
                        ProgressView().controlSize(.small)
                        Text(appState.recorder.processingStep.isEmpty
                             ? "Yogurt is turning this meeting into memory…"
                             : appState.recorder.processingStep)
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
                    if isEditing {
                        editor
                    } else if meeting.hasSummary {
                        summary
                    } else {
                        Text("No summary for this meeting.")
                            .foregroundStyle(.secondary)
                    }
                }

                if !isEditing {
                    outcomes
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .toolbar {
            if meeting.processingState == .ready {
                ToolbarItem {
                    Button(isEditing ? "Done" : "Edit Notes") {
                        if isEditing { saveEdits() } else { beginEditing() }
                    }
                }
            }
        }
    }

    // MARK: Read mode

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

    @ViewBuilder
    private var outcomes: some View {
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

    // MARK: Edit mode

    private var editor: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            TextField("Title", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                SectionHeader(title: "TLDR")
                TextEditor(text: $draftTLDR)
                    .font(Theme.bodyFont())
                    .frame(minHeight: 64)
                    .scrollContentBackground(.hidden)
                    .padding(Theme.Space.s)
                    .yogurtCard()
            }

            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                SectionHeader(title: "Notes (Markdown)")
                TextEditor(text: $draftNotes)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 260)
                    .scrollContentBackground(.hidden)
                    .padding(Theme.Space.s)
                    .yogurtCard()
            }
        }
    }

    private func beginEditing() {
        draftTitle = meeting.title
        draftTLDR = meeting.tldr
        draftNotes = meeting.summaryMarkdown
        isEditing = true
    }

    private func saveEdits() {
        meeting.title = draftTitle.trimmingCharacters(in: .whitespaces)
        meeting.tldr = draftTLDR
        meeting.summaryMarkdown = draftNotes
        try? modelContext.save()
        isEditing = false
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
                            TranscriptRow(segment: segment, meeting: meeting)
                        }
                    }
                    .padding(Theme.Space.l)
                    .frame(maxWidth: 720, alignment: .leading)
                }
            }
        }
    }
}

/// One transcript line. Remote speaker labels are clickable: renaming
/// "Speaker 1" to a real name applies across the whole meeting.
struct TranscriptRow: View {
    let segment: TranscriptSegment
    let meeting: Meeting

    @Environment(\.modelContext) private var modelContext
    @State private var showRename = false
    @State private var draftName = ""

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Text(timeLabel)
                .font(Theme.monoTime())
                .foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                speakerLabel
                Text(segment.text)
                    .font(Theme.bodyFont())
                    .lineSpacing(2)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private var speakerLabel: some View {
        if segment.isMe {
            Text("You")
                .font(Theme.metaFont())
                .foregroundStyle(Theme.accent)
        } else {
            Button {
                draftName = meeting.displayName(forSpeaker: segment.speaker)
                showRename = true
            } label: {
                HStack(spacing: 3) {
                    Text(meeting.displayName(forSpeaker: segment.speaker))
                    Image(systemName: "pencil")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
                .font(Theme.metaFont())
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Rename this speaker for the whole meeting")
            .popover(isPresented: $showRename) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("Rename \(segment.speaker)")
                        .font(Theme.sectionFont())
                    TextField("Name", text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .onSubmit(applyRename)
                    HStack {
                        Spacer()
                        Button("Rename", action: applyRename)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(Theme.Space.l)
            }
        }
    }

    private func applyRename() {
        meeting.rename(speaker: segment.speaker, to: draftName)
        try? modelContext.save()
        showRename = false
    }

    private var timeLabel: String {
        let seconds = segment.startMs / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Live transcript

/// Shown in the detail pane while this meeting is actively being recorded:
/// the merged live transcript plus the rolling structured state.
struct LiveTranscriptView: View {
    @Environment(AppState.self) private var appState
    let meeting: Meeting

    var body: some View {
        HSplitView {
            transcript
                .frame(minWidth: 320)
            LiveStatePanel(meeting: meeting)
                .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(Array(meeting.sortedSegments.enumerated()), id: \.offset) { _, segment in
                        TranscriptRow(segment: segment, meeting: meeting)
                    }

                    if !appState.recorder.systemPartial.isEmpty {
                        PartialRow(speaker: "Speaker 1", text: appState.recorder.systemPartial)
                    }
                    if !appState.recorder.micPartial.isEmpty {
                        PartialRow(speaker: "You", text: appState.recorder.micPartial)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(Theme.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: meeting.segments.count) {
                withAnimation { proxy.scrollTo("bottom") }
            }
        }
    }
}

/// Provisional partial text from the Realtime stream — visible immediately,
/// replaced by the completed segment, never persisted.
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

/// The rolling structured state, refreshed every ~45 s during the meeting.
private struct LiveStatePanel: View {
    let meeting: Meeting

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if let state = meeting.liveState, !state.isEmpty {
                    if !state.summary.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            SectionHeader(title: "So far", icon: "sparkles")
                            Text(state.summary)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineSpacing(2)
                        }
                    }
                    if !state.actionItems.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            SectionHeader(title: "Action items", icon: "checkmark.circle")
                            ForEach(state.actionItems, id: \.task) { item in
                                liveItem(
                                    item.task,
                                    detail: [item.owner, item.dueAsSpoken]
                                        .filter { !$0.isEmpty }
                                        .joined(separator: " · ")
                                )
                            }
                        }
                    }
                    if !state.decisions.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            SectionHeader(title: "Decisions", icon: "arrow.triangle.branch")
                            ForEach(state.decisions, id: \.text) { decision in
                                liveItem(decision.text, detail: "")
                            }
                        }
                    }
                    if !state.openQuestions.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            SectionHeader(title: "Open questions", icon: "questionmark.circle")
                            ForEach(state.openQuestions, id: \.self) { question in
                                liveItem(question, detail: "")
                            }
                        }
                    }
                    if !state.risks.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            SectionHeader(title: "Risks", icon: "exclamationmark.triangle")
                            ForEach(state.risks, id: \.self) { risk in
                                liveItem(risk, detail: "")
                            }
                        }
                    }
                } else {
                    VStack(spacing: Theme.Space.s) {
                        Image(systemName: "sparkles")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                        Text("Yogurt updates decisions and action items here as the meeting unfolds.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Space.xxl)
                }
            }
            .padding(Theme.Space.l)
        }
        .background(Theme.subtleFill)
    }

    private func liveItem(_ text: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(text).font(.callout)
            if !detail.isEmpty {
                Text(detail)
                    .font(Theme.metaFont())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(Theme.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .yogurtCard()
    }
}
