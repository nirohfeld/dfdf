import SwiftData
import SwiftUI

/// ⌘K — Raycast-style search across everything Yogurt remembers.
struct CommandPaletteView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            // Dim + click-away layer.
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 0) {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search meetings, people, projects…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18))
                        .focused($focused)
                        .onSubmit { openFirstResult() }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.Space.l)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(results) { result in
                            Button {
                                open(result)
                            } label: {
                                HStack(spacing: Theme.Space.m) {
                                    Image(systemName: result.icon)
                                        .frame(width: 20)
                                        .foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(result.title).font(Theme.bodyFont())
                                        if !result.subtitle.isEmpty {
                                            Text(result.subtitle)
                                                .font(Theme.metaFont())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(result.kind)
                                        .font(Theme.metaFont())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, Theme.Space.l)
                                .padding(.vertical, Theme.Space.s)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        if results.isEmpty && !query.isEmpty {
                            Text("Nothing in memory matches “\(query)”.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(Theme.Space.l)
                        }
                    }
                    .padding(.vertical, Theme.Space.s)
                }
                .frame(maxHeight: 320)
            }
            .frame(width: 560)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.l, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
            .padding(.top, 90)
        }
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }

    // MARK: Search

    private struct SearchResult: Identifiable {
        enum Target {
            case meeting(Meeting)
            case sidebar(SidebarItem)
        }
        let id = UUID()
        let icon: String
        let title: String
        let subtitle: String
        let kind: String
        let target: Target
    }

    private var results: [SearchResult] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()

        var results: [SearchResult] = []
        let meetings = (try? modelContext.fetch(
            FetchDescriptor<Meeting>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        )) ?? []

        if needle.isEmpty {
            // Zero-state: recent meetings as jump targets.
            for meeting in meetings.prefix(6) {
                results.append(.init(
                    icon: "waveform", title: meeting.title,
                    subtitle: meeting.startedAt.formatted(date: .abbreviated, time: .shortened),
                    kind: "Meeting", target: .meeting(meeting)
                ))
            }
            return results
        }

        for meeting in meetings where matches(needle, meeting.title, meeting.tldr) {
            results.append(.init(
                icon: "waveform", title: meeting.title, subtitle: meeting.tldr,
                kind: "Meeting", target: .meeting(meeting)
            ))
        }

        let people = (try? modelContext.fetch(FetchDescriptor<Person>())) ?? []
        for person in people where matches(needle, person.name, person.role, person.notes) {
            results.append(.init(
                icon: "person", title: person.name,
                subtitle: [person.role, person.company?.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                kind: "Person", target: .sidebar(.people)
            ))
        }

        let companies = (try? modelContext.fetch(FetchDescriptor<Company>())) ?? []
        for company in companies where matches(needle, company.name, company.notes) {
            results.append(.init(
                icon: "building.2", title: company.name, subtitle: "",
                kind: "Company", target: .sidebar(.companies)
            ))
        }

        let projects = (try? modelContext.fetch(FetchDescriptor<Project>())) ?? []
        for project in projects where matches(needle, project.name, project.notes) {
            results.append(.init(
                icon: "square.stack.3d.up", title: project.name, subtitle: "",
                kind: "Project", target: .sidebar(.projects)
            ))
        }

        return Array(results.prefix(20))
    }

    private func matches(_ needle: String, _ haystacks: String...) -> Bool {
        haystacks.contains { $0.lowercased().contains(needle) }
    }

    // MARK: Actions

    private func open(_ result: SearchResult) {
        switch result.target {
        case .meeting(let meeting):
            appState.open(meeting: meeting)
        case .sidebar(let item):
            appState.sidebarSelection = item
        }
        dismiss()
    }

    private func openFirstResult() {
        if let first = results.first { open(first) }
    }

    private func dismiss() {
        appState.isCommandPaletteVisible = false
        query = ""
    }
}
