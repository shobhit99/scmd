import AppKit
import ApplicationServices

/// Frames in this file are Accessibility frames (origin at the primary
/// display's top left, y grows down) unless the name says Cocoa.
@MainActor
enum Windows {
    private struct Target {
        let window: AXUIElement
        let app: AXUIElement
        let pid: pid_t
        let appName: String
    }

    // MARK: - Commands

    /// Windows on screen, front to back, including ones covered by others.
    static func list() throws -> Output {
        try AX.requirePermission()
        let onScreen = onScreenWindows().filter { !$0.isOverlay }
        // Each app takes about 20 ms to answer, so skip those with no window.
        var found: [CGWindowID: (app: String, title: String, frame: CGRect)] = [:]
        for pid in Set(onScreen.map(\.pid)) {
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else { continue }
            for window in AX.windows(of: AX.application(pid)) {
                guard let id = AX.windowID(window), let frame = AX.frame(of: window) else { continue }
                let title = AX.attribute(kAXTitleAttribute, of: window) as? String ?? ""
                found[id] = (app.localizedName ?? "Unknown", title, frame)
            }
        }
        let rows = onScreen.compactMap { info in found[info.id].map { (id: info.id, window: $0) } }
        return Output(
            text: rows.isEmpty ? "No windows on this Space" : rows.map {
                "\($0.id)\t\($0.window.app)\t\($0.window.title)\t\(describe($0.window.frame))"
            }.joined(separator: "\n"),
            fields: ["windows": rows.map {
                ["id": Int($0.id), "app": $0.window.app, "title": $0.window.title,
                 "frame": json($0.window.frame)] as [String: Any]
            }]
        )
    }

    static func perform(_ action: WindowAction, on selector: WindowTarget) async throws -> Output {
        try AX.requirePermission()
        let target = try resolve(selector)
        let window = target.window

        switch action {
        case .focus:
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            NSRunningApplication(processIdentifier: target.pid)?.activate()
            return result(action, target)
        case .minimize:
            guard AX.set(kAXMinimizedAttribute, true, on: window) == .success else {
                throw Failure.failed("\(target.appName)'s window can't be minimized")
            }
            return result(action, target)
        case .fullscreen:
            guard let isFullscreen = AX.flag("AXFullScreen", of: window),
                  AX.set("AXFullScreen", !isFullscreen, on: window) == .success else {
                throw Failure.failed("\(target.appName)'s window can't go fullscreen")
            }
            return result(action, target, extra: ["fullscreen": !isFullscreen])
        default:
            break
        }

        // macOS accepts frame writes on a fullscreen window and ignores them.
        guard AX.flag("AXFullScreen", of: window) != true else {
            throw Failure.failed("\(target.appName)'s window is fullscreen. Run `scmd window fullscreen` on it first")
        }
        if action == .nextDesktop || action == .previousDesktop {
            try await Spaces.carry(window, pid: target.pid, action == .nextDesktop ? .next : .previous)
            return result(action, target)
        }
        guard let before = AX.frame(of: window) else {
            throw Failure.failed("Couldn't read \(target.appName)'s window frame")
        }
        let key = "\(target.pid):\(AX.windowID(window) ?? 0)"

        if action == .zoom {
            try zoom(target)
            RestoreFrames.save(before, for: key)
            return result(action, target)
        }

        let wanted = try targetFrame(for: action, current: before, restoreKey: key)
        let landed = place(target, at: wanted)
        // A no-op request (already in place) is fine; a refused one is not.
        if !isClose(before, wanted), isClose(before, landed) {
            throw Failure.failed("\(target.appName)'s window refused to move or resize")
        }
        if action != .restore { RestoreFrames.save(before, for: key) }
        return result(action, target, extra: [
            "frame": json(landed),
            // False when the app clamped the size, e.g. to its minimum width.
            "exact": isClose(landed, wanted),
        ])
    }

    // MARK: - Choosing the window

    private static func resolve(_ selector: WindowTarget) throws -> Target {
        switch selector {
        case .frontmost:
            let onScreen = onScreenWindows()
            if let app = NSWorkspace.shared.frontmostApplication,
               let target = try? focusedWindow(of: app), let id = AX.windowID(target.window),
               onScreen.contains(where: { $0.id == id && !$0.isOverlay }) {
                return target
            }
            // An agent's own overlay can be frontmost. The user means the
            // window behind it.
            for info in onScreen where !info.isOverlay {
                if let target = try? resolve(.id(info.id)) { return target }
            }
            throw Failure.notFound("No window is open on this Space")
        case .app(let query):
            return try focusedWindow(of: Apps.running(query))
        case .id(let id):
            // Unlike the on-screen list, this also finds minimized windows.
            var value = UnsafeRawPointer(bitPattern: UInt(id))
            let info = (CGWindowListCreateDescriptionFromArray(CFArrayCreate(nil, &value, 1, nil))
                as? [[String: Any]])?.first
            guard let pid = info?[kCGWindowOwnerPID as String] as? pid_t else {
                throw Failure.notFound("No window has id \(id). Ids change; run `scmd windows` again")
            }
            let app = AX.application(pid)
            guard let window = AX.windows(of: app).first(where: { AX.windowID($0) == id }) else {
                throw Failure.notFound("Window \(id) isn't controllable, or is on another Space")
            }
            let name = info?[kCGWindowOwnerName as String] as? String ?? "Unknown"
            return Target(window: window, app: app, pid: pid, appName: name)
        }
    }

    private static func focusedWindow(of app: NSRunningApplication) throws -> Target {
        let element = AX.application(app.processIdentifier)
        let name = app.localizedName ?? "The app"
        guard let window = AX.element(kAXFocusedWindowAttribute, of: element)
            ?? AX.element(kAXMainWindowAttribute, of: element)
            ?? AX.windows(of: element).first else {
            throw Failure.notFound("\(name) has no window on this Space")
        }
        return Target(window: window, app: element, pid: app.processIdentifier, appName: name)
    }

    private struct OnScreenWindow {
        let id: CGWindowID
        let pid: pid_t
        /// Above the normal window level: launchers, HUDs, agent overlays.
        let isOverlay: Bool
    }

    /// Front to back.
    private static func onScreenWindows() -> [OnScreenWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (info as? [[String: Any]] ?? []).compactMap {
            guard let id = $0[kCGWindowNumber as String] as? CGWindowID,
                  let pid = $0[kCGWindowOwnerPID as String] as? pid_t else { return nil }
            return OnScreenWindow(id: id, pid: pid, isOverlay: $0[kCGWindowLayer as String] as? Int != 0)
        }
    }

    // MARK: - Moving it

    private static func targetFrame(
        for action: WindowAction, current: CGRect, restoreKey: String
    ) throws -> CGRect {
        if action == .restore {
            guard let saved = RestoreFrames.frame(for: restoreKey) else {
                throw Failure.notFound("Nothing to restore: scmd hasn't moved this window")
            }
            return saved
        }
        let cocoa = flipped(current)
        // Left to right, then top to bottom: the order "next display" reads in.
        let screens = NSScreen.screens.sorted {
            ($0.frame.minX, -$0.frame.maxY) < ($1.frame.minX, -$1.frame.maxY)
        }
        let center = CGPoint(x: cocoa.midX, y: cocoa.midY)
        guard let index = screens.firstIndex(where: { $0.frame.contains(center) })
            ?? screens.indices.max(by: { overlap(screens[$0], cocoa) < overlap(screens[$1], cocoa) }) else {
            throw Failure.failed("No display is attached")
        }
        let visible = screens[index].visibleFrame

        if action == .nextDisplay || action == .previousDisplay {
            guard screens.count > 1 else { throw Failure.failed("Only one display is attached") }
            let offset = action == .nextDisplay ? 1 : screens.count - 1
            let destination = screens[(index + offset) % screens.count].visibleFrame
            return flipped(WindowAction.displayMoveFrame(current: cocoa, from: visible, to: destination))
        }
        guard let frame = action.frame(current: cocoa, visible: visible, fillMargin: fillMargin()) else {
            throw Failure.failed("\(action.rawValue) isn't supported")
        }
        return flipped(frame)
    }

    /// Returns where the window actually landed.
    private static func place(_ target: Target, at wanted: CGRect) -> CGRect {
        // Chrome and Electron animate resizes while this is on.
        let enhanced = "AXEnhancedUserInterface"
        let wasEnhanced = AX.flag(enhanced, of: target.app) == true
        if wasEnhanced { AX.set(enhanced, false, on: target.app) }
        defer { if wasEnhanced { AX.set(enhanced, true, on: target.app) } }

        // Shrink, move, then size again in case the first size was clamped
        // against the old position.
        AX.setSize(wanted.size, on: target.window)
        AX.setOrigin(wanted.origin, on: target.window)
        AX.setSize(wanted.size, on: target.window)
        var landed = AX.frame(of: target.window) ?? wanted
        if abs(landed.minX - wanted.minX) > 2 || abs(landed.minY - wanted.minY) > 2 {
            // Some apps clamp to the display they think they're on: move first.
            AX.setOrigin(wanted.origin, on: target.window)
            AX.setSize(wanted.size, on: target.window)
            AX.setOrigin(wanted.origin, on: target.window)
            landed = AX.frame(of: target.window) ?? landed
        }
        return landed
    }

    private static func zoom(_ target: Target) throws {
        // Gate on the advertised action, not the returned status: macOS
        // reports an error for this action even when the window zooms.
        // Pressing the button instead would go fullscreen.
        let candidates = [kAXZoomButtonAttribute, kAXFullScreenButtonAttribute]
            .compactMap { AX.element($0, of: target.window) } + [target.window]
        guard let button = candidates.first(where: {
            AX.actions(of: $0).contains("AXZoomWindow")
        }) else { throw Failure.failed("\(target.appName)'s window can't be zoomed") }
        AXUIElementPerformAction(button, "AXZoomWindow" as CFString)
    }

    /// macOS's own "Tiled windows have margins" setting. Absent means on.
    private static func fillMargin() -> CGFloat {
        let stored = CFPreferencesCopyAppValue(
            "EnableTiledWindowMargins" as CFString, "com.apple.WindowManager" as CFString
        ) as? NSNumber
        return stored?.boolValue == false ? 0 : 8
    }

    // MARK: - Geometry helpers

    /// Cocoa and Accessibility frames differ by a flip about the primary
    /// display's height, so the same function converts both ways.
    private static func flipped(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func overlap(_ screen: NSScreen, _ rect: CGRect) -> CGFloat {
        let shared = screen.frame.intersection(rect)
        return shared.width * shared.height
    }

    private static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2
            && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    // MARK: - Output helpers

    private static func result(_ action: WindowAction, _ target: Target, extra: [String: Any] = [:]) -> Output {
        var fields: [String: Any] = ["action": action.rawValue, "app": target.appName]
        if let id = AX.windowID(target.window) { fields["id"] = Int(id) }
        return Output(text: "\(target.appName): \(action.rawValue)", fields: fields.merging(extra) { $1 })
    }

    private static func json(_ frame: CGRect) -> [String: Int] {
        ["x": Int(frame.minX), "y": Int(frame.minY), "width": Int(frame.width), "height": Int(frame.height)]
    }

    private static func describe(_ frame: CGRect) -> String {
        "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }
}

/// Each command is its own process, so what `restore` returns to lives in a
/// small cache file. Only the last 100 windows are kept.
enum RestoreFrames {
    private struct Entry: Codable {
        let key: String
        let frame: CGRect
    }

    private static let file = URL.cachesDirectory.appending(path: "scmd/restore-frames.json")

    static func frame(for key: String) -> CGRect? {
        load().last { $0.key == key }?.frame
    }

    static func save(_ frame: CGRect, for key: String) {
        let entries = (load().filter { $0.key != key } + [Entry(key: key, frame: frame)]).suffix(100)
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? JSONEncoder().encode(Array(entries)).write(to: file, options: .atomic)
    }

    private static func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
