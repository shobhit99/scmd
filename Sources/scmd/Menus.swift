import AppKit

/// Menu bar commands of any app, ported from SuperCmd's `MenuBarReader`.
@MainActor
enum Menus {
    private struct Item {
        let path: [String]
        let element: AXUIElement
        var title: String { path.last ?? "" }
        var fullName: String { path.joined(separator: " > ") }
    }

    static func list(matching query: String, in target: WindowTarget) throws -> Output {
        let app = try application(target)
        let found = items(of: app).filter { matches(query, $0.fullName) }
        // One line per menu keeps a whole app readable at a glance.
        var menus: [(name: String, titles: [String])] = []
        for item in found {
            let menu = item.path.dropLast().joined(separator: " > ")
            if menus.last?.name == menu { menus[menus.count - 1].titles.append(item.title) }
            else { menus.append((menu, [item.title])) }
        }
        return Output(
            text: found.isEmpty ? "No matching menu items"
                : menus.map { "\($0.name): " + $0.titles.joined(separator: ", ") }.joined(separator: "\n"),
            fields: ["app": app.localizedName ?? "", "items": found.map(\.fullName)]
        )
    }

    static func press(_ query: String, in target: WindowTarget) async throws -> Output {
        guard !query.isEmpty else { throw Failure.usage("Which menu item? See `scmd menus`") }
        let app = try application(target)
        let items = items(of: app)
        let wanted = normalized(query)
        // An exact title or path first; `pick` reports anything ambiguous.
        let exact = items.filter { normalized($0.title) == wanted || normalized($0.fullName) == wanted }
        let item = exact.count == 1 ? exact[0]
            : try Apps.pick(query, from: exact.isEmpty ? items : exact, name: \.fullName, what: "menu item")
        app.activate()
        // Electron apps drop the command, yet report success, until they
        // have keyboard focus back. Nothing reports when that is.
        try await Task.sleep(for: .milliseconds(250))
        AXUIElementPerformAction(item.element, kAXPressAction as CFString)
        return Output(text: item.fullName, fields: ["item": item.fullName])
    }

    private static func application(_ target: WindowTarget) throws -> NSRunningApplication {
        try AX.requirePermission()
        switch target {
        case .app(let name): return try Apps.running(name)
        case .id: throw Failure.usage("Menus take --app, not --id")
        case .frontmost:
            guard let app = NSWorkspace.shared.frontmostApplication else { throw Failure.notFound("No app is active") }
            return app
        }
    }

    /// Enabled items only. The Apple and Services menus aren't the app's own.
    private static func items(of app: NSRunningApplication) -> [Item] {
        guard let bar = AX.element(kAXMenuBarAttribute, of: AX.application(app.processIdentifier)) else { return [] }
        var found: [Item] = []
        func collect(_ parent: AXUIElement, path: [String]) {
            guard path.count <= 6 else { return }
            for child in AX.children(of: parent) where found.count < 1500 {
                guard let title = AX.string(kAXTitleAttribute, of: child), !title.isEmpty, title != "Services",
                      AX.flag(kAXEnabledAttribute, of: child) != false else { continue }
                if let submenu = AX.children(of: child).first {
                    collect(submenu, path: path + [title])
                } else if !path.isEmpty {
                    found.append(Item(path: path + [title], element: child))
                }
            }
        }
        for menu in AX.children(of: bar).dropFirst() {
            guard let title = AX.string(kAXTitleAttribute, of: menu),
                  let submenu = AX.children(of: menu).first else { continue }
            collect(submenu, path: [title])
        }
        return found
    }
}
