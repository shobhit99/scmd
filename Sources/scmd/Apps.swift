import AppKit

struct InstalledApp: Equatable {
    let name: String
    let url: URL
}

@MainActor
enum Apps {
    /// Opens or switches to an app, waiting until macOS confirms it.
    static func open(_ query: String) async throws -> Output {
        guard !query.isEmpty else { throw Failure.usage("Open what? Try `scmd open Safari`") }
        let app = try resolve(query)
        let wasRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleURL?.standardizedFileURL == app.url.standardizedFileURL
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
        } catch {
            throw Failure.failed("Couldn't open \(app.name): \(error.localizedDescription)")
        }
        return Output(
            text: wasRunning ? "Switched to \(app.name)" : "Opened \(app.name)",
            fields: ["app": app.name, "path": app.url.path, "wasRunning": wasRunning]
        )
    }

    static func list(matching query: String) -> Output {
        let kinds = byKind().map { kind in
            (name: kind.name, apps: kind.apps.filter { matches(query, $0.name + " " + kind.name) })
        }.filter { !$0.apps.isEmpty }
        return Output(
            text: kinds.isEmpty ? "No matching apps"
                : kinds.map { "\($0.name): " + $0.apps.map(\.name).joined(separator: ", ") }.joined(separator: "\n"),
            fields: ["apps": kinds.flatMap { kind in
                kind.apps.map { ["name": $0.name, "kind": kind.name, "path": $0.url.path] }
            }]
        )
    }

    /// Installed apps by what they are, from each app's own category, so an
    /// agent can tell that Dia is a browser.
    static func byKind() -> [(name: String, apps: [InstalledApp])] {
        let browsers = Set(Browser.installed().map(InstalledApp.init(at:)).map(\.name))
        let kinds = Dictionary(grouping: installed()) { app -> String in
            if browsers.contains(app.name) { return "Browsers" }
            let info = NSDictionary(contentsOf: app.url.appending(path: "Contents/Info.plist"))
            let category = (info?["LSApplicationCategoryType"] as? String)?.split(separator: ".").last ?? ""
            return category.isEmpty ? "Other" : category.replacing("-", with: " ").capitalized
        }
        return kinds.map { kind in
            (kind.key, kind.value.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
        // Browsers first and the leftovers last.
        .sorted { ($0.0 == "Browsers" ? 0 : $0.0 == "Other" ? 2 : 1, $0.0) < ($1.0 == "Browsers" ? 0 : $1.0 == "Other" ? 2 : 1, $1.0) }
    }

    static func defaultBrowser() -> InstalledApp? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).map(InstalledApp.init(at:))
    }

    // MARK: - Running apps

    private static func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    static func running(_ query: String) throws -> NSRunningApplication {
        if let app = runningApps().first(where: { $0.bundleIdentifier == query }) { return app }
        return try pick(query, from: runningApps(), name: { $0.localizedName ?? "" }, what: "running app")
    }

    static func listRunning() -> Output {
        let front = NSWorkspace.shared.frontmostApplication
        let names = runningApps().map { ($0.localizedName ?? "Unknown") + ($0 == front ? " (active)" : "") }
        return Output(text: names.joined(separator: ", "), fields: ["apps": names])
    }

    static func quit(_ query: String) throws -> Output {
        let app = try running(query)
        // Asks like Command+Q, so the app can still offer to save.
        guard app.terminate() else { throw Failure.failed("\(app.localizedName ?? query) refused to quit") }
        return Output(text: "Asked \(app.localizedName ?? query) to quit")
    }

    static func hide(_ query: String) throws -> Output {
        let app = try running(query)
        app.hide()
        return Output(text: "Hid \(app.localizedName ?? query)")
    }

    private static func resolve(_ query: String) throws -> InstalledApp {
        let workspace = NSWorkspace.shared
        if ["browser", "defaultbrowser"].contains(normalized(query)) {
            guard let app = defaultBrowser() else { throw Failure.notFound("No default browser is set") }
            return app
        }
        if query.contains("/") {
            let url = URL(fileURLWithPath: (query as NSString).expandingTildeInPath)
            guard url.pathExtension == "app", FileManager.default.fileExists(atPath: url.path) else {
                throw Failure.notFound("No app at \(query)")
            }
            return InstalledApp(at: url)
        }
        if query.contains("."), let url = workspace.urlForApplication(withBundleIdentifier: query) {
            return InstalledApp(at: url)
        }
        return try pick(query, from: installed(), name: \.name, what: "app")
    }

    /// The best tier of matches wins: exact, then prefix, then the start of a
    /// later word, then anywhere. A tie is reported instead of guessed, so an
    /// agent can ask or retry with a full name.
    nonisolated static func pick<T>(
        _ query: String, from items: [T], name: (T) -> String, what: String
    ) throws -> T {
        let wanted = normalized(query)
        let tiers: [(String) -> Bool] = [
            { normalized($0) == wanted },
            { normalized($0).hasPrefix(wanted) },
            { $0.split(separator: " ").contains { normalized(String($0)).hasPrefix(wanted) } },
            { normalized($0).contains(wanted) },
        ]
        if !wanted.isEmpty {
            for matches in tiers {
                let found = items.filter { matches(name($0)) }
                if found.count == 1 { return found[0] }
                if found.count > 1 {
                    throw Failure.notFound(
                        "More than one \(what) matches \"\(query)\"", candidates: found.map(name).sorted()
                    )
                }
            }
        }
        throw Failure.notFound("No \(what) matches \"\(query)\"")
    }

    /// Bundles in the standard folders, plus one level of subfolders
    /// (Utilities, vendor folders). First hit wins for a repeated name.
    private static func installed() -> [InstalledApp] {
        let roots = [
            "/Applications", NSHomeDirectory() + "/Applications", "/System/Applications",
            // Safari lives here; Finder has no home in an Applications folder.
            "/System/Cryptexes/App/System/Applications",
        ]
        var seen = Set(["Finder"])
        var apps = [InstalledApp(at: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))]
        func scan(_ folder: URL, descend: Bool) {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            )) ?? []
            for item in items {
                if item.pathExtension == "app" {
                    let app = InstalledApp(at: item)
                    if seen.insert(app.name).inserted { apps.append(app) }
                } else if descend, item.hasDirectoryPath {
                    scan(item, descend: false)
                }
            }
        }
        for root in roots { scan(URL(fileURLWithPath: root), descend: true) }
        return apps
    }
}

extension InstalledApp {
    init(at url: URL) {
        self.init(name: url.deletingPathExtension().lastPathComponent, url: url)
    }
}
