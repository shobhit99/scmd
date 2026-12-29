import AppKit
import Sparkle

/// Updates scmd from its GitHub releases. Updates download by themselves and
/// install when scmd quits, so no window appears while an agent is working.
/// If scmd stays open for long, the menu bar item offers the update instead.
@MainActor
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    let menuItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    private var controller: SPUStandardUpdaterController?

    func start() {
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self
        )
        self.controller = controller
        menuItem.target = controller
        menuItem.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Only a check the person asked for may open a window.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { menuItem.title = "Update to \(version)…" }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { menuItem.title = "Check for Updates…" }
    }
}
