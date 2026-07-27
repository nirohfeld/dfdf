import AppKit
import Foundation
import Observation

/// Watches for conferencing apps so Yogurt can offer to start listening the
/// moment a meeting begins — without ever joining the call itself.
@MainActor
@Observable
final class MeetingDetectionService {

    struct ConferencingApp {
        let bundlePrefix: String
        let name: String
    }

    /// Known conferencing clients, matched by bundle-identifier prefix.
    /// Browser-based meetings (Meet in Chrome, for example) can't be detected
    /// this way — the user starts those sessions manually.
    static let knownApps: [ConferencingApp] = [
        .init(bundlePrefix: "us.zoom.xos", name: "Zoom"),
        .init(bundlePrefix: "com.microsoft.teams", name: "Microsoft Teams"),
        .init(bundlePrefix: "com.tinyspeck.slackmacgap", name: "Slack"),
        .init(bundlePrefix: "com.cisco.webexmeetingsapp", name: "Webex"),
        .init(bundlePrefix: "Cisco-Systems.Spark", name: "Webex"),
        .init(bundlePrefix: "com.apple.FaceTime", name: "FaceTime"),
        .init(bundlePrefix: "com.hnc.Discord", name: "Discord"),
        .init(bundlePrefix: "com.gather.Gather", name: "Gather"),
        .init(bundlePrefix: "com.pop.pop.app", name: "Pop"),
    ]

    /// Name of the conferencing app currently running, if any.
    private(set) var detectedApp: String?

    /// True while a detected app is running and the user hasn't dismissed
    /// the nudge for it.
    var shouldNudge: Bool { detectedApp != nil && detectedApp != dismissedApp }

    private var dismissedApp: String?
    private var timer: Timer?
    var isEnabled = true {
        didSet { if !isEnabled { detectedApp = nil } }
    }

    func start() {
        guard timer == nil else { return }
        poll()
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        detectedApp = nil
    }

    /// The user declined to record this app's meeting; stay quiet until the
    /// app quits and relaunches.
    func dismissNudge() {
        dismissedApp = detectedApp
    }

    private func poll() {
        guard isEnabled else { return }
        let running = NSWorkspace.shared.runningApplications
        let match = Self.knownApps.first { app in
            running.contains { ($0.bundleIdentifier ?? "").hasPrefix(app.bundlePrefix) }
        }
        let name = match?.name
        if name != detectedApp {
            detectedApp = name
            if name == nil { dismissedApp = nil }
        }
    }
}
