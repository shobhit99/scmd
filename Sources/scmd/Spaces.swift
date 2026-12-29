import AppKit
import Carbon.HIToolbox

/// Switching desktops, and carrying a window along. Ported from SuperCmd's
/// `SpaceSwitcher` and `SpaceWindowCarry`; the comments there record how each
/// value was measured.
@MainActor
enum Spaces {
    enum Direction {
        case next, previous
    }

    private struct Layout {
        let ids: [UInt64]
        let current: Int

        func index(_ direction: Direction) -> Int? {
            let index = direction == .next ? current + 1 : current - 1
            return ids.indices.contains(index) ? index : nil
        }
    }

    // MARK: - Switching

    static func move(_ direction: Direction) async throws -> Output {
        try AX.requirePermission()
        // The gesture acts on the display under the pointer.
        guard let display = displayID(at: CGEvent(source: nil)?.location ?? .zero),
              let before = layout(of: display) else { throw Failure.failed("Couldn't read the desktops") }
        guard before.index(direction) != nil else { throw Failure.failed("There's no desktop on that side") }
        postSwipe(direction)
        try await Task.sleep(for: .milliseconds(160))
        if layout(of: display)?.current == before.current {
            // Some macOS builds filter the gesture. This one animates.
            try pressSpaceShortcut(direction)
            try await Task.sleep(for: .milliseconds(700))
        }
        guard layout(of: display)?.current != before.current else { throw Failure.failed("The desktop didn't change") }
        return Output(text: "Switched desktop")
    }

    /// A trackpad swipe so fast that macOS skips the slide animation.
    private static func postSwipe(_ direction: Direction) {
        let sign: Double = direction == .next ? 1 : -1
        for phase: Int64 in [1, 2, 4] { // began, changed, ended
            guard let event = CGEvent(source: nil) else { return }
            func set(_ field: UInt32, _ value: Int64) {
                event.setIntegerValueField(CGEventField(rawValue: field)!, value: value)
            }
            set(55, 30)  // Dock control event
            set(110, 23) // Dock swipe
            set(132, phase)
            set(123, 1)  // horizontal
            event.setDoubleValueField(CGEventField(rawValue: 124)!, value: sign * Double(Float.leastNonzeroMagnitude))
            event.setDoubleValueField(CGEventField(rawValue: 129)!, value: sign * 2000)
            event.setDoubleValueField(CGEventField(rawValue: 130)!, value: sign * 2000)
            event.post(tap: .cgSessionEventTap)
        }
    }

    private static func pressSpaceShortcut(_ direction: Direction) throws {
        try SystemActions.script("""
        with timeout of 3 seconds
            tell application "System Events" to key code \(direction == .next ? kVK_RightArrow : kVK_LeftArrow) \
        using control down
        end timeout
        """)
    }

    // MARK: - Carrying a window

    /// macOS moves another app's window between desktops only while its title
    /// bar is held down. The press lands on empty title bar, never drags, and
    /// is always released.
    static func carry(_ window: AXUIElement, pid: pid_t, _ direction: Direction) async throws {
        guard let id = AX.windowID(window),
              [nil, kAXStandardWindowSubrole].contains(AX.string(kAXSubroleAttribute, of: window)) else {
            throw Failure.failed("This window can't be moved between desktops")
        }
        NSRunningApplication(processIdentifier: pid)?.activate()
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        try await Task.sleep(for: .milliseconds(450))

        guard let frame = AX.frame(of: window), let display = displayID(at: CGPoint(x: frame.midX, y: frame.midY)),
              let before = layout(of: display) else { throw Failure.failed("Couldn't read the desktops") }
        guard let target = before.index(direction) else { throw Failure.failed("There's no desktop on that side") }
        guard let grab = grabPoint(in: frame, avoiding: titleBarControls(of: window, frame: frame)),
              topWindow(at: grab) == id else {
            throw Failure.failed("No free spot on the title bar to hold")
        }

        let pointer = CGEvent(source: nil)?.location
        func mouse(_ type: CGEventType) {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: grab, mouseButton: .left)?
                .post(tap: .cgSessionEventTap)
        }
        do {
            mouse(.leftMouseDown)
            // A press left down would strand the whole Mac in a drag.
            defer {
                mouse(.leftMouseUp)
                if let pointer { CGWarpMouseCursorPosition(pointer) }
            }
            try await Task.sleep(for: .milliseconds(500))
            // macOS ignores the swipe while a window is held.
            try pressSpaceShortcut(direction)
            for _ in 0..<40 where layout(of: display)?.current != target {
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        try await Task.sleep(for: .milliseconds(500))
        guard spaces(of: id).contains(before.ids[target]) else {
            throw Failure.failed("The window didn't move to the other desktop")
        }
    }

    /// The gap between the close and minimize buttons if it's free, or the
    /// middle of the widest free stretch of the same row.
    nonisolated static func grabPoint(in frame: CGRect, avoiding controls: [CGRect]) -> CGPoint? {
        let row = frame.minY + 5
        let blocked = controls.filter { $0.minY - 3 <= row && row <= $0.maxY + 3 }
            .map { ($0.minX - 6, $0.maxX + 6) }.sorted { $0.0 < $1.0 }
        var free: [(CGFloat, CGFloat)] = [], start = frame.minX + 10
        for (low, high) in blocked + [(frame.maxX - 10, .infinity)] {
            if min(low, frame.maxX - 10) - start >= 12 { free.append((start, min(low, frame.maxX - 10))) }
            start = max(start, high)
        }
        let preferred = frame.minX + 30
        if free.contains(where: { $0.0 <= preferred && preferred <= $0.1 }) { return CGPoint(x: preferred, y: row) }
        return free.max { $0.1 - $0.0 < $1.1 - $1.0 }.map { CGPoint(x: ($0.0 + $0.1) / 2, y: row) }
    }

    /// Anything in the title bar a press would activate instead of hold.
    private static func titleBarControls(of window: AXUIElement, frame: CGRect) -> [CGRect] {
        let band = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 44)
        let passive: Set<String> = ["AXGroup", "AXToolbar", "AXSplitGroup", "AXUnknown", "AXWindow"]
        let harmless: Set<String> = ["AXShowMenu", "AXScrollToVisible", "AXRaise"]
        var controls: [CGRect] = [], budget = 400
        func walk(_ element: AXUIElement, depth: Int) {
            for child in AX.children(of: element) where depth < 12 && budget > 0 {
                budget -= 1
                guard let childFrame = AX.frame(of: child), childFrame.intersects(band) else { continue }
                if !passive.contains(AX.string(kAXRoleAttribute, of: child) ?? "AXUnknown")
                    || !harmless.isSuperset(of: AX.actions(of: child)) {
                    controls.append(childFrame)
                } else {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(window, depth: 0)
        for name in [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXFullScreenButtonAttribute] {
            if let button = AX.element(name, of: window), let frame = AX.frame(of: button) { controls.append(frame) }
        }
        return controls
    }

    /// Higher layers are screen-wide system windows that pass clicks through.
    private static func topWindow(at point: CGPoint) -> CGWindowID? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (info as? [[String: Any]] ?? []).first {
            guard let layer = $0[kCGWindowLayer as String] as? Int, (0...8).contains(layer),
                  ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = $0[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return frame.contains(point)
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    // MARK: - Reading desktops (private, read-only)

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    private static func connection() -> Int32? {
        dlsym(skyLight, "CGSMainConnectionID")
            .map { unsafeBitCast($0, to: (@convention(c) () -> Int32).self)() }
    }

    private static func layout(of display: String) -> Layout? {
        typealias Copy = @convention(c) (Int32, CFString?) -> Unmanaged<CFArray>?
        guard let connection = connection(), let symbol = dlsym(skyLight, "CGSCopyManagedDisplaySpaces"),
              let all = unsafeBitCast(symbol, to: Copy.self)(connection, nil)?.takeRetainedValue() as? [[String: Any]],
              // One entry covers every screen when displays share Spaces.
              let entry = all.count == 1 ? all[0] : all.first(where: { $0["Display Identifier"] as? String == display }),
              let current = (entry["Current Space"] as? [String: Any])?["id64"] as? NSNumber else { return nil }
        let ids = (entry["Spaces"] as? [[String: Any]] ?? []).compactMap { ($0["id64"] as? NSNumber)?.uint64Value }
        return ids.firstIndex(of: current.uint64Value).map { Layout(ids: ids, current: $0) }
    }

    private static func spaces(of window: CGWindowID) -> [UInt64] {
        typealias Copy = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
        guard let connection = connection(), let symbol = dlsym(skyLight, "CGSCopySpacesForWindows") else { return [] }
        let ids = unsafeBitCast(symbol, to: Copy.self)(connection, 7, [NSNumber(value: window)] as CFArray)?
            .takeRetainedValue() as? [NSNumber]
        return ids?.map(\.uint64Value) ?? []
    }

    private static func displayID(at point: CGPoint) -> String? {
        var display: CGDirectDisplayID = 0, count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
