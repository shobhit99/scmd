import AppKit

@MainActor
enum Doctor {
    enum Automation: String {
        case allowed
        case denied = "denied in System Settings > Privacy & Security > Automation"
        case notAsked = "not asked yet"
        case notRunning = "not running, so not checked"
    }

    static func check(prompt: Bool) async -> Output {
        let accessibility = accessibility(prompt: prompt)
        let screen = screenRecording(prompt: prompt)
        var lines = [
            "Accessibility: " + (accessibility ? "allowed" : "missing (windows, menus, media keys)"),
            "Screen Recording: " + (screen ? "allowed" : "missing (screenshots only)"),
        ]
        if prompt { await startSystemEvents() }
        var controlled: [String: String] = [:]
        for app in automationTargets() {
            let status = await automation(of: app.id, prompt: prompt).rawValue
            controlled[app.name] = status
            lines.append("Control \(app.name): \(status)")
        }
        if !prompt, lines.contains(where: { !$0.hasSuffix("allowed") }) {
            lines.append("\nRun `scmd doctor --prompt` to allow what's missing.")
        }
        return Output(
            text: lines.joined(separator: "\n"),
            fields: ["accessibility": accessibility, "screenRecording": screen, "automation": controlled]
        )
    }

    // MARK: - Setup window

    static func request(_ permission: Onboarding.Permission) async {
        switch permission {
        case .accessibility: _ = accessibility(prompt: true)
        case .screenRecording: _ = screenRecording(prompt: true)
        case .automation:
            await startSystemEvents()
            for app in automationTargets() { _ = await automation(of: app.id, prompt: true) }
        }
    }

    static func statuses() async -> [Onboarding.Permission: Onboarding.Status] {
        var controlled: [Automation] = []
        for app in automationTargets() { controlled.append(await automation(of: app.id, prompt: false)) }
        return [
            .accessibility: accessibility(prompt: false) ? .allowed : .missing,
            .screenRecording: screenRecording(prompt: false) ? .allowed : .missing,
            .automation: overall(controlled),
        ]
    }

    /// Closed apps are left out: macOS asks about those on first use.
    nonisolated static func overall(_ statuses: [Automation]) -> Onboarding.Status {
        if statuses.contains(.denied) { return .denied }
        if statuses.contains(.notAsked) || !statuses.contains(.allowed) { return .missing }
        return .allowed
    }

    // MARK: - Checks

    private static func accessibility(prompt: Bool) -> Bool {
        // The literal is kAXTrustedCheckOptionPrompt, a global var Swift 6
        // refuses to read as concurrency-safe.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": prompt] as CFDictionary)
    }

    private static func screenRecording(prompt: Bool) -> Bool {
        CGPreflightScreenCaptureAccess() || (prompt && CGRequestScreenCaptureAccess())
    }

    private static func automationTargets() -> [(id: String, name: String)] {
        [("com.apple.finder", "Finder"), ("com.apple.systemevents", "System Events")]
            + Browser.installed().compactMap { url in
                guard Browser.kind(of: url).scripting != nil,
                      let id = Bundle(url: url)?.bundleIdentifier else { return nil }
                return (id, InstalledApp(at: url).name)
            }
    }

    /// macOS can only ask about a running app, and this one has no windows
    /// and quits by itself when idle.
    private static func startSystemEvents() async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systemevents") else { return }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: options)
    }

    /// Waits for the person's answer when prompting, so never on the main
    /// thread.
    private nonisolated static func automation(of bundleID: String, prompt: Bool) async -> Automation {
        var target = AEAddressDesc()
        let bytes = Array(bundleID.utf8)
        AECreateDesc(typeApplicationBundleID, bytes, bytes.count, &target)
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, prompt) {
        case noErr: return .allowed
        case OSStatus(procNotFound): return .notRunning
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notAsked
        }
    }
}
