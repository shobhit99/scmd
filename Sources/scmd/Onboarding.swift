import AppKit
import Observation

/// State behind the setup window: which page is showing and which
/// permissions macOS has granted.
@MainActor
@Observable
final class Onboarding {
    enum Page: Int, CaseIterable {
        case start, permissions, ready
    }

    enum Permission: String, CaseIterable, Identifiable {
        case accessibility, automation, screenRecording

        var id: Self { self }

        var title: String {
            switch self {
            case .accessibility: "Accessibility"
            case .automation: "Automation"
            case .screenRecording: "Screen Recording"
            }
        }

        var detail: String {
            switch self {
            case .accessibility: "windows, menus, media keys"
            case .automation: "browser tabs, system actions"
            case .screenRecording: "optional, only needed for screenshots"
            }
        }

        var isOptional: Bool { self == .screenRecording }

        fileprivate var settingsPane: String {
            switch self {
            case .accessibility: "Privacy_Accessibility"
            case .automation: "Privacy_Automation"
            case .screenRecording: "Privacy_ScreenCapture"
            }
        }
    }

    enum Status {
        case missing, allowed, denied
    }

    var page: Page
    var statuses: [Permission: Status] = [:]
    /// The permission macOS is asking about right now.
    var asking: Permission?
    /// True for a moment after the prompt is copied.
    var copied = false
    /// False when another app, or `scmd bar` in a terminal, has the shortcut.
    var hasShortcut = true
    /// Closes the window. The bar keeps running.
    @ObservationIgnored var close: () -> Void = {}

    @ObservationIgnored private var asked: Set<Permission> = []
    @ObservationIgnored private var polling: Task<Void, Never>?

    init(page: Page) {
        self.page = page
    }

    func status(_ permission: Permission) -> Status { statuses[permission] ?? .missing }

    /// True once everything that isn't optional is allowed.
    var isReady: Bool {
        Permission.allCases.allSatisfy { $0.isOptional || status($0) == .allowed }
    }

    // MARK: - Pages

    func next() { page = Page(rawValue: page.rawValue + 1) ?? page }
    func back() { page = Page(rawValue: page.rawValue - 1) ?? page }

    func copyPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Instructions.text(), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    // MARK: - Permissions

    /// Asks macOS the first time. macOS only shows its prompt once, so after
    /// that this opens System Settings.
    func request(_ permission: Permission) {
        guard asking == nil else { return }
        guard status(permission) != .denied, asked.insert(permission).inserted else {
            openSettings(permission)
            return
        }
        asking = permission
        Task {
            await Doctor.request(permission)
            asking = nil
            await refresh()
        }
    }

    private func openSettings(_ permission: Permission) {
        let pane = "x-apple.systempreferences:com.apple.preference.security?" + permission.settingsPane
        NSWorkspace.shared.open(URL(string: pane)!)
    }

    /// macOS doesn't announce a change made in System Settings.
    func startPolling() {
        guard polling == nil else { return }
        polling = Task {
            while !Task.isCancelled {
                if asking == nil { await refresh() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    private func refresh() async {
        let latest = await Doctor.statuses()
        if latest != statuses { statuses = latest }
    }
}
