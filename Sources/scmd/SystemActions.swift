import AppKit

/// Ported from SuperCmd's `SystemAction` / `SystemActionRunner`. Volume is
/// its own command, so the volume presets aren't repeated here.
enum SystemAction: String, CaseIterable {
    case dismissNotifications = "dismiss-notifications"
    case ejectDisks = "eject-disks"
    case emptyTrash = "empty-trash", openTrash = "open-trash"
    case toggleAppearance = "toggle-appearance"
    case hideOthers = "hide-others", quitAll = "quit-all", quitOthers = "quit-others"
    case lock, sleep, sleepDisplays = "sleep-displays"
    case logOut = "log-out", restart, shutDown = "shut-down"
    case showDesktop = "show-desktop", screenSaver = "screen-saver"
    case playPause = "play-pause", nextTrack = "next-track", previousTrack = "previous-track"

    private static let shortNames: [String: SystemAction] = [
        "darkmode": .toggleAppearance, "lockscreen": .lock, "play": .playPause, "pause": .playPause,
        "next": .nextTrack, "previous": .previousTrack, "reboot": .restart,
    ]

    init?(name: String) {
        let key = normalized(name)
        guard let action = Self.shortNames[key]
            ?? Self.allCases.first(where: { normalized($0.rawValue) == key }) else { return nil }
        self = action
    }

    /// Actions that can lose work or data if an agent runs them by mistake.
    var needsConfirmation: Bool {
        switch self {
        case .emptyTrash, .quitAll, .quitOthers, .logOut, .restart, .shutDown: true
        default: false
        }
    }
}

@MainActor
enum SystemActions {
    static func perform(_ action: SystemAction) async throws -> Output {
        var fields: [String: Any] = ["action": action.rawValue]
        switch action {
        case .dismissNotifications: try launch("/usr/bin/killall", ["NotificationCenter"])
        case .ejectDisks: try script(#"tell application "Finder" to eject (every disk whose ejectable is true)"#)
        case .emptyTrash: try script(#"tell application "Finder" to empty trash"#)
        case .openTrash:
            guard NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) else {
                throw Failure.failed("Couldn't open the Trash")
            }
        case .toggleAppearance:
            // One script, so the read and the write can't race.
            let dark = try script(#"""
            tell application "System Events" to tell appearance preferences
                set dark mode to not dark mode
                return dark mode
            end tell
            """#).booleanValue
            fields["dark"] = dark
        case .hideOthers: otherApps(keepingFrontmost: true).forEach { $0.hide() }
        case .quitAll: otherApps(keepingFrontmost: false).forEach { $0.terminate() }
        case .quitOthers: otherApps(keepingFrontmost: true).forEach { $0.terminate() }
        case .lock: try lockScreen()
        case .sleep: try script(#"tell application "System Events" to sleep"#)
        case .sleepDisplays: try launch("/usr/bin/pmset", ["displaysleepnow"])
        // These three events show macOS's own confirmation dialog.
        case .logOut: try script(#"tell application "loginwindow" to «event aevtlogo»"#)
        case .restart: try script(#"tell application "loginwindow" to «event aevtrrst»"#)
        case .shutDown: try script(#"tell application "loginwindow" to «event aevtrsdn»"#)
        case .showDesktop: try postF11()
        case .screenSaver:
            _ = try await NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"),
                configuration: NSWorkspace.OpenConfiguration()
            )
        case .playPause: try postMediaKey(16)
        case .nextTrack: try postMediaKey(17)
        case .previousTrack: try postMediaKey(18)
        }
        return Output(text: "Done: \(action.rawValue)", fields: fields)
    }

    // MARK: - Volume

    enum VolumeChange: Equatable {
        case read, step(Int), level(Int), mute(Bool)

        init(_ words: [String]) throws {
            switch (words.first, words.count) {
            case (nil, _): self = .read
            case ("up", 1): self = .step(5)
            case ("down", 1): self = .step(-5)
            case ("mute", 1): self = .mute(true)
            case ("unmute", 1): self = .mute(false)
            case (let word?, 1):
                guard let level = Int(word.hasSuffix("%") ? String(word.dropLast()) : word),
                      (0...100).contains(level) else { fallthrough }
                self = .level(level)
            default: throw Failure.usage("Use: scmd volume [up | down | mute | unmute | 0-100]")
            }
        }

        var script: String {
            switch self {
            case .read: ""
            case .level(let level): "set volume output volume \(level)"
            case .mute(let muted): "set volume output muted \(muted)"
            case .step(let delta):
                // Louder also unmutes, like the hardware key.
                """
                set newLevel to (output volume of (get volume settings)) + (\(delta))
                if newLevel > 100 then set newLevel to 100
                if newLevel < 0 then set newLevel to 0
                set volume output volume newLevel\(delta > 0 ? " without output muted" : "")
                """
            }
        }
    }

    static func volume(_ words: [String]) throws -> Output {
        let change = try VolumeChange(words)
        // HDMI and some USB outputs have no software volume and read back as
        // `missing value`, which the coercion turns into an error.
        guard let state = try? script(change.script + """

        set current to get volume settings
        return {(output volume of current) as integer, output muted of current}
        """), let level = state.atIndex(1)?.int32Value, let muted = state.atIndex(2)?.booleanValue else {
            throw Failure.failed("Couldn't change the volume. This output may not support it")
        }
        return Output(
            text: "Volume \(level)%\(muted ? " (muted)" : "")",
            fields: ["volume": Int(level), "muted": muted]
        )
    }

    // MARK: - Helpers

    /// Regular apps other than the one scmd is running under, so an agent
    /// can't quit itself halfway through.
    private static func otherApps(keepingFrontmost: Bool) -> [NSRunningApplication] {
        let callers = callerPIDs()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !callers.contains($0.processIdentifier)
                && !(keepingFrontmost && $0.processIdentifier == front)
        }
    }

    static func callerPIDs() -> Set<pid_t> {
        var found: Set<pid_t> = []
        var pid = getppid()
        while pid > 1, found.insert(pid).inserted {
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.stride
            var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
            pid = info.kp_eproc.e_ppid
        }
        return found
    }

    @discardableResult
    static func script(_ source: String) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        guard let result = NSAppleScript(source: source)?.executeAndReturnError(&error), error == nil else {
            if error?[NSAppleScript.errorNumber] as? Int == -1743 {
                throw Failure.missing("Automation")
            }
            throw Failure.failed(error?[NSAppleScript.errorMessage] as? String ?? "The script failed")
        }
        return result
    }

    static func launch(_ path: String, _ arguments: [String]) throws {
        let process = try Process.run(URL(fileURLWithPath: path), arguments: arguments)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure.failed("\(path) exited with \(process.terminationStatus)")
        }
    }

    /// The call behind the Apple menu's Lock Screen. Sleeping the display
    /// instead would leave the Mac unlocked during the password grace period.
    private static func lockScreen() throws {
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        guard let handle = dlopen(path, RTLD_LAZY), let symbol = dlsym(handle, "SACLockScreenImmediate"),
              unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)() == 0 else {
            throw Failure.failed("Couldn't lock the screen. It is still unlocked")
        }
    }

    /// Show Desktop's default key. There is no public call for it.
    private static func postF11() throws {
        try AX.requirePermission()
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 0x67, keyDown: down)?.post(tap: .cghidEventTap)
        }
    }

    /// The hardware media keys, so this reaches whichever app is playing.
    /// macOS drops the event silently without Accessibility.
    private static func postMediaKey(_ key: Int) throws {
        try AX.requirePermission()
        for state in [0xa, 0xb] {
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: key << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
