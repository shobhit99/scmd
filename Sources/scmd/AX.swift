import AppKit
import ApplicationServices

/// The only way to tie an Accessibility window to its window-server id.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Thin wrappers over the Accessibility API.
@MainActor
enum AX {
    static func requirePermission() throws {
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
    }

    static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        // The default is 6 seconds, so one hung app would stall every command.
        AXUIElementSetMessagingTimeout(element, 1)
        return element
    }

    static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func element(_ name: String, of parent: AXUIElement) -> AXUIElement? {
        guard let value = attribute(name, of: parent),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func flag(_ name: String, of element: AXUIElement) -> Bool? {
        (attribute(name, of: element) as? NSNumber)?.boolValue
    }

    /// Real windows only; Finder's desktop, for one, isn't an AXWindow.
    static func windows(of app: AXUIElement) -> [AXUIElement] {
        (attribute(kAXWindowsAttribute, of: app) as? [AXUIElement] ?? []).filter {
            attribute(kAXRoleAttribute, of: $0) as? String == kAXWindowRole
        }
    }

    static func windowID(_ window: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(window, &id) == .success && id != 0 ? id : nil
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: window),
              let extent = attribute(kAXSizeAttribute, of: window),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(extent) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &origin)
        AXValueGetValue(extent as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    @discardableResult
    static func set(_ name: String, _ value: Bool, on element: AXUIElement) -> AXError {
        AXUIElementSetAttributeValue(element, name as CFString, value as CFBoolean)
    }

    static func setSize(_ size: CGSize, on window: AXUIElement) {
        var size = size
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    }

    static func setOrigin(_ origin: CGPoint, on window: AXUIElement) {
        var origin = origin
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
    }

    static func children(of element: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
    }

    static func string(_ name: String, of element: AXUIElement) -> String? {
        attribute(name, of: element) as? String
    }

    static func actions(of element: AXUIElement) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        return names as? [String] ?? []
    }
}
