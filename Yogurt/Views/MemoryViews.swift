import SwiftData
import SwiftUI

// MARK: - People

struct PeopleView: View {
    @Query(sort: \Person.lastSeen, order: .reverse) private var people: [Person]
    @State private var selected: Person?

    var body: some View {
        HSplitView {
            MemoryList(
                items: people,
                selection: $selected,
                empty: ("person.2", "No one yet", "People you meet with will appear here automatically after your first summarized meeting.")
            ) { person in
                HStack(spacing: Theme.Space.m) {
                    InitialsAvatar(name: person.name)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.name).font(.body.weight(.medium))
                        Text(subtitle(for: person))
                            .font(Theme.metaFont())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let person = selected ?? people.first {
            PersonDetail(person: person)
        } else {
            EmptyState(icon: "person.2", title: "No person selected", message: "")
        }
    }

    private func subtitle(for person: Person) -> String {
        var parts: [String] = []
        if !person.role.isEmpty { parts.append(person.role) }
        if let company = person.company { parts.append(company.name) }
        return parts.isEmpty ? "\(person.meetings.count) meetings" : parts.joined(separator: " · ")
    }
}

private struct PersonDetail: View {
    @Environment(AppState.self) private var appState
    let person: Person

    var body: some View {
        MemoryDetail(
            title: person.name,
            avatar: AnyView(InitialsAvatar(name: person.name, size: 44)),
            pills: pills,
            notes: person.notes,
            meetings: person.meetings
        ) {
            let openItems = person.ownedActionItems.filter { !$0.isDone }
            if !openItems.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader(title: "They owe", icon: "checkmark.circle")
                    ForEach(openItems, id: \.createdAt) { item in
                        ActionItemRow(item: item, showMeeting: true)
                    }
                }
            }
        }
    }

    private var pills: [(String, String)] {
        var result: [(String, String)] = []
        if !person.role.isEmpty { result.append(("briefcase", person.role)) }
        if let company = person.company { result.append(("building.2", company.name)) }
        return result
    }
}

// MARK: - Companies

struct CompaniesView: View {
    @Query(sort: \Company.lastSeen, order: .reverse) private var companies: [Company]
    @State private var selected: Company?

    var body: some View {
        HSplitView {
            MemoryList(
                items: companies,
                selection: $selected,
                empty: ("building.2", "No companies yet", "Companies mentioned in your meetings will collect here.")
            ) { company in
                HStack(spacing: Theme.Space.m) {
                    InitialsAvatar(name: company.name)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(company.name).font(.body.weight(.medium))
                        Text("\(company.people.count) people · \(company.meetings.count) meetings")
                            .font(Theme.metaFont())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let company = selected ?? companies.first {
            MemoryDetail(
                title: company.name,
                avatar: AnyView(InitialsAvatar(name: company.name, size: 44)),
                pills: [],
                notes: company.notes,
                meetings: company.meetings
            ) {
                if !company.people.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "People", icon: "person.2")
                        ForEach(company.people, id: \.normalizedName) { person in
                            HStack(spacing: Theme.Space.m) {
                                InitialsAvatar(name: person.name, size: 24)
                                Text(person.name).font(Theme.bodyFont())
                                if !person.role.isEmpty {
                                    Text(person.role)
                                        .font(Theme.metaFont())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(Theme.Space.s)
                        }
                    }
                }
            }
        } else {
            EmptyState(icon: "building.2", title: "No company selected", message: "")
        }
    }
}

// MARK: - Projects

struct ProjectsView: View {
    @Query(sort: \Project.lastSeen, order: .reverse) private var projects: [Project]
    @State private var selected: Project?

    var body: some View {
        HSplitView {
            MemoryList(
                items: projects,
                selection: $selected,
                empty: ("square.stack.3d.up", "No projects yet", "Projects and initiatives discussed in meetings will collect here.")
            ) { project in
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name).font(.body.weight(.medium))
                    Text("\(project.meetings.count) meetings · last \(project.lastSeen.formatted(date: .abbreviated, time: .omitted))")
                        .font(Theme.metaFont())
                        .foregroundStyle(.secondary)
                }
            }
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let project = selected ?? projects.first {
            MemoryDetail(
                title: project.name,
                avatar: AnyView(
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Theme.accent)
                ),
                pills: [],
                notes: project.notes,
                meetings: project.meetings
            ) { EmptyView() }
        } else {
            EmptyState(icon: "square.stack.3d.up", title: "No project selected", message: "")
        }
    }
}

// MARK: - Shared scaffolding

/// Generic selectable list used by all three memory tabs.
private struct MemoryList<Item: PersistentModel & Identifiable, Row: View>: View {
    let items: [Item]
    @Binding var selection: Item?
    let empty: (icon: String, title: String, message: String)
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        Group {
            if items.isEmpty {
                EmptyState(icon: empty.icon, title: empty.title, message: empty.message)
            } else {
                List(items, selection: $selection) { item in
                    row(item)
                        .tag(item)
                        .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
    }
}

/// Shared layout for a memory entity's detail pane: identity, accumulated
/// notes, extra sections, and meeting history.
struct MemoryDetail<Extra: View>: View {
    @Environment(AppState.self) private var appState
    let title: String
    let avatar: AnyView
    let pills: [(icon: String, text: String)]
    let notes: String
    let meetings: [Meeting]
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                HStack(spacing: Theme.Space.m) {
                    avatar
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(Theme.titleFont())
                        if !pills.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(pills, id: \.text) { pill in
                                    Pill(text: pill.text, icon: pill.icon)
                                }
                            }
                        }
                    }
                }

                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "What Yogurt knows", icon: "brain")
                        Text(notes)
                            .font(Theme.bodyFont())
                            .lineSpacing(4)
                            .padding(Theme.Space.l)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .yogurtCard()
                    }
                }

                extra()

                if !meetings.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader(title: "Meeting history", icon: "waveform")
                        ForEach(meetings.sorted { $0.startedAt > $1.startedAt }) { meeting in
                            Button {
                                appState.open(meeting: meeting)
                            } label: {
                                HStack {
                                    Text(meeting.title).font(Theme.bodyFont()).lineLimit(1)
                                    Spacer()
                                    Text(meeting.startedAt.formatted(date: .abbreviated, time: .omitted))
                                        .font(Theme.metaFont())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(Theme.Space.m)
                                .yogurtCard()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(Theme.Space.xl)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
