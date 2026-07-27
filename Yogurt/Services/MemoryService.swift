import Foundation
import SwiftData

/// Yogurt's long-term memory: merges each meeting's extracted entities into
/// a persistent graph of people, companies, and projects, so knowledge
/// compounds across every meeting the user ever has.
@MainActor
final class MemoryService {

    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: Merge

    func apply(_ intelligence: MeetingIntelligence, to meeting: Meeting) {
        var companiesByKey: [String: Company] = [:]

        for ref in intelligence.companies where !ref.name.isEmpty {
            let company = upsertCompany(named: ref.name)
            appendNote(ref.context, to: &company.notes)
            company.lastSeen = meeting.startedAt
            companiesByKey[company.normalizedName] = company
            link(company, to: meeting)
        }

        var peopleByName: [String: Person] = [:]

        for ref in intelligence.people where !ref.name.isEmpty && ref.name != "You" {
            let person = upsertPerson(named: ref.name)
            if !ref.role.isEmpty { person.role = ref.role }
            appendNote(ref.context, to: &person.notes)
            person.lastSeen = meeting.startedAt
            if !ref.company.isEmpty {
                let key = Person.normalize(ref.company)
                let company = companiesByKey[key] ?? upsertCompany(named: ref.company)
                companiesByKey[key] = company
                person.company = company
            }
            peopleByName[person.normalizedName] = person
            link(person, to: meeting)
        }

        for ref in intelligence.projects where !ref.name.isEmpty {
            let project = upsertProject(named: ref.name)
            appendNote(ref.context, to: &project.notes)
            project.lastSeen = meeting.startedAt
            link(project, to: meeting)
        }

        // A re-run of the final pass (retry, reprocess) replaces the
        // meeting's extracted outcomes rather than duplicating them.
        for stale in meeting.decisions { modelContext.delete(stale) }
        for stale in meeting.actionItems where !stale.isDone { modelContext.delete(stale) }

        for ref in intelligence.decisions where !ref.text.isEmpty {
            let decision = Decision(text: ref.text, context: ref.context)
            decision.evidence = ref.sourceSegmentIDs.joined(separator: ",")
            decision.createdAt = meeting.startedAt
            decision.meeting = meeting
            modelContext.insert(decision)
        }

        for ref in intelligence.actionItems where !ref.title.isEmpty {
            let item = ActionItem(title: ref.title, details: ref.details, due: ref.due)
            item.deadline = ref.deadline
            item.status = ref.status.isEmpty ? "proposed" : ref.status
            item.confidence = min(max(ref.confidence, 0), 1)
            item.evidence = ref.sourceSegmentIDs.joined(separator: ",")
            item.createdAt = meeting.startedAt
            item.meeting = meeting
            if !ref.owner.isEmpty, ref.owner != "You" {
                item.owner = peopleByName[Person.normalize(ref.owner)] ?? upsertPerson(named: ref.owner)
            }
            modelContext.insert(item)
        }

        try? modelContext.save()
    }

    // MARK: Context for prompting

    /// A compact snapshot of what Yogurt already knows, fed back into the
    /// intelligence pass so names resolve consistently across meetings.
    func contextSnippet(for meeting: Meeting, limit: Int = 30) -> String {
        var lines: [String] = []

        let people = (try? modelContext.fetch(
            FetchDescriptor<Person>(sortBy: [SortDescriptor(\.lastSeen, order: .reverse)])
        )) ?? []
        for person in people.prefix(limit) {
            var line = "- \(person.name)"
            if !person.role.isEmpty { line += ", \(person.role)" }
            if let company = person.company { line += " at \(company.name)" }
            lines.append(line)
        }

        let projects = (try? modelContext.fetch(
            FetchDescriptor<Project>(sortBy: [SortDescriptor(\.lastSeen, order: .reverse)])
        )) ?? []
        for project in projects.prefix(limit / 2) {
            lines.append("- Project: \(project.name)")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: Upserts

    private func upsertPerson(named name: String) -> Person {
        let key = Person.normalize(name)
        let descriptor = FetchDescriptor<Person>(predicate: #Predicate { $0.normalizedName == key })
        if let existing = try? modelContext.fetch(descriptor).first {
            return existing
        }
        let person = Person(name: name)
        modelContext.insert(person)
        return person
    }

    private func upsertCompany(named name: String) -> Company {
        let key = Person.normalize(name)
        let descriptor = FetchDescriptor<Company>(predicate: #Predicate { $0.normalizedName == key })
        if let existing = try? modelContext.fetch(descriptor).first {
            return existing
        }
        let company = Company(name: name)
        modelContext.insert(company)
        return company
    }

    private func upsertProject(named name: String) -> Project {
        let key = Person.normalize(name)
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.normalizedName == key })
        if let existing = try? modelContext.fetch(descriptor).first {
            return existing
        }
        let project = Project(name: name)
        modelContext.insert(project)
        return project
    }

    // MARK: Helpers

    private func appendNote(_ note: String, to notes: inout String) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !notes.contains(trimmed) else { return }
        notes = notes.isEmpty ? "• \(trimmed)" : notes + "\n• \(trimmed)"
    }

    private func link(_ person: Person, to meeting: Meeting) {
        if !meeting.people.contains(where: { $0.normalizedName == person.normalizedName }) {
            meeting.people.append(person)
        }
    }

    private func link(_ company: Company, to meeting: Meeting) {
        if !meeting.companies.contains(where: { $0.normalizedName == company.normalizedName }) {
            meeting.companies.append(company)
        }
    }

    private func link(_ project: Project, to meeting: Meeting) {
        if !meeting.projects.contains(where: { $0.normalizedName == project.normalizedName }) {
            meeting.projects.append(project)
        }
    }
}
