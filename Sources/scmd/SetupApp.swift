import AppKit
import SwiftUI

/// scmd opened as an app: runs the bar in the background with a menu bar icon,
/// and shows the setup window whenever the app is opened.
@MainActor
final class SetupApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let shared = SetupApp()
    private static let seenKey = "hasSeenSetup"

    private let model: Onboarding
    private lazy var window = Self.makeWindow(model)
    private var statusItem: NSStatusItem?
    private let updater = Updater()

    override init() {
        let hasSeenSetup = UserDefaults.standard.bool(forKey: Self.seenKey)
        model = Onboarding(page: !hasSeenSetup ? .start : AXIsProcessTrusted() ? .ready : .permissions)
        super.init()
    }

    static func run() -> Never {
        let app = NSApplication.shared
        app.delegate = shared
        app.mainMenu = menu()
        app.run()
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Now, not on close: macOS may restart scmd to apply a permission.
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        model.hasShortcut = CommandBar.start(visible: false)
        model.close = { [weak self] in self?.window.close() }
        updater.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = AgentMark.menuBarImage()
        statusItem?.menu = statusMenu()
        show()
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return false
    }

    @objc private func openOnboarding() {
        model.page = .start
        show()
    }

    private func show() {
        // In the Dock only while the window is open.
        NSApp.setActivationPolicy(.regular)
        model.startPolling()
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
        NSApp.setActivationPolicy(.accessory)
    }

    static func makeWindow(_ model: Onboarding) -> NSWindow {
        let content = NSHostingView(rootView: OnboardingView(model: model))
        // The page is drawn under the title bar, so don't add its height.
        content.safeAreaRegions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: content.fittingSize),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.contentView = content
        window.title = "scmd"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        // Opens on the current desktop, even over a full-screen app, instead
        // of switching back to the one it was first opened on.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center()
        return window
    }

    // MARK: - Menus

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Onboarding", action: #selector(openOnboarding), keyEquivalent: "").target = self
        menu.addItem(updater.menuItem)
        menu.addItem(.separator())
        for (title, address) in [("Website", "https://supercmd.sh"), ("GitHub", "https://github.com/shobhit99/scmd")] {
            let item = menu.addItem(withTitle: title, action: #selector(openLink), keyEquivalent: "")
            item.target = self
            item.representedObject = URL(string: address)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit scmd", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    @objc private func openLink(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) }
    }

    private static func menu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit scmd", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = app
        let menu = NSMenu()
        menu.addItem(item)
        menu.addItem(CommandBar.editMenu())
        return menu
    }
}
