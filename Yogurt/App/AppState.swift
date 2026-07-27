import Foundation
import Observation
import SwiftData

/// Sidebar destinations.
enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case today
    case meetings
    case people
    case companies
    case projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .meetings: return "Meetings"
        case .people: return "People"
        case .companies: return "Companies"
        case .projects: return "Projects"
        }
    }

    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .meetings: return "waveform"
        case .people: return "person.2"
        case .companies: return "building.2"
        case .projects: return "square.stack.3d.up"
        }
    }
}

/// Root observable object: owns the services and app-wide navigation state.
@MainActor
@Observable
final class AppState {
    let recorder = RecordingCoordinator()
    let detection = MeetingDetectionService()

    var sidebarSelection: SidebarItem = .today
    /// Meeting opened in the detail column, if any.
    var openMeetingID: PersistentIdentifier?
    var isCommandPaletteVisible = false
    /// One-time acknowledgment that the user is responsible for any
    /// required participant consent before recording.
    var showConsentPrompt = false

    private var intelligence: IntelligenceService?

    func bootstrap(modelContext: ModelContext) {
        guard intelligence == nil else { return }
        let intelligence = IntelligenceService(modelContext: modelContext)
        self.intelligence = intelligence
        recorder.configure(modelContext: modelContext, intelligence: intelligence)
        detection.isEnabled = SettingsStore.autoDetectMeetings
        detection.start()
        // Enforce the retention window for any audio left over from
        // earlier sessions.
        MeetingAudioStore.purgeExpired()
    }

    func open(meeting: Meeting) {
        sidebarSelection = .meetings
        openMeetingID = meeting.persistentModelID
    }

    func toggleRecording() {
        if !recorder.isRecording && !SettingsStore.consentAcknowledged {
            showConsentPrompt = true
            return
        }
        Task {
            if recorder.isRecording {
                await recorder.stopSession()
            } else {
                await recorder.startSession(sourceApp: detection.detectedApp)
            }
        }
    }

    /// Called when the user confirms the consent prompt.
    func acknowledgeConsentAndStart() {
        SettingsStore.consentAcknowledged = true
        showConsentPrompt = false
        toggleRecording()
    }
}
