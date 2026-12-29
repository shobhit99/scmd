import AppKit

/// How a browser exposes its tabs to AppleScript.
enum BrowserKind {
    case chromium, safari, dia

    init?(scriptingDefinition text: String) {
        if text.contains("active tab index") { self = .chromium }
        else if text.contains("DiaTabFc") { self = .dia }
        else if text.contains("current tab") { self = .safari }
        else { return nil }
    }

    /// Returns {window id, {titles}, {URLs}} for every window.
    func listScript(bundleID: String) -> String {
        let title = self == .safari ? "name" : "title"
        return """
        tell application id "\(bundleID)"
            set found to {}
            repeat with w in windows
                try
                    set end of found to {(id of w) as text, \(title) of every tab of w, URL of every tab of w}
                end try
            end repeat
            return found
        end tell
        """
    }

    func focusScript(bundleID: String, window: String, tab: Int) -> String {
        let select = switch self {
        case .chromium: "set active tab index of w to \(tab)\n                    set index of w to 1"
        case .safari: "set current tab of w to tab \(tab) of w\n                    set index of w to 1"
        case .dia: "focus (tab \(tab) of w)"
        }
        return """
        tell application id "\(bundleID)"
            repeat with w in windows
                if ((id of w) as text) is "\(window)" then
                    \(select)
                    exit repeat
                end if
            end repeat
            activate
        end tell
        """
    }
}

struct BrowserTab: Equatable {
    let browser: String
    let bundleID: String
    let window: String
    /// One-based, as AppleScript counts.
    let index: Int
    let title: String
    let url: String
}

@MainActor
enum Browser {
    /// Browsers that can be listed as such but have no tab scripting we know.
    private static let otherBrowsers: Set<String> = [
        "org.mozilla.firefox", "company.thebrowser.Browser", "app.zen-browser.zen", "com.kagi.kagimacOS",
    ]

    /// Apps that open web links and really are browsers. Editors and
    /// utilities register for https too, so the link handler isn't enough.
    static func kind(of url: URL) -> (isBrowser: Bool, scripting: BrowserKind?) {
        guard let bundle = Bundle(url: url) else { return (false, nil) }
        if let name = bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") as? String,
           let file = bundle.url(forResource: name, withExtension: nil),
           let text = try? String(contentsOf: file, encoding: .utf8),
           let kind = BrowserKind(scriptingDefinition: text) {
            return (true, kind)
        }
        return (otherBrowsers.contains(bundle.bundleIdentifier ?? ""), nil)
    }

    static func installed() -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .filter { !$0.path.contains("/Library/Caches/") && kind(of: $0).isBrowser }
    }

    // MARK: - Tabs

    static func listTabs(matching query: String) throws -> Output {
        let tabs = match(query, in: try openTabs())
        return Output(
            text: tabs.isEmpty ? "No matching tabs" : tabs.map {
                "\($0.browser): \($0.title)  \(shortURL($0.url))"
            }.joined(separator: "\n"),
            fields: ["tabs": tabs.map { ["browser": $0.browser, "title": $0.title, "url": $0.url] }]
        )
    }

    /// Switches to the best match. Picking the first of several is safe:
    /// nothing changes but which tab is in front.
    static func switchTab(to query: String) throws -> Output {
        guard !query.isEmpty else { throw Failure.usage("Which tab? Try `scmd tab youtube`") }
        guard let tab = match(query, in: try openTabs()).first else {
            throw Failure.notFound("No open tab matches \"\(query)\"")
        }
        guard let kind = running().first(where: { $0.id == tab.bundleID })?.kind else {
            throw Failure.failed("\(tab.browser) just quit")
        }
        try SystemActions.script(kind.focusScript(bundleID: tab.bundleID, window: tab.window, tab: tab.index))
        return Output(text: "Switched to \(tab.title)", fields: ["title": tab.title, "url": tab.url])
    }

    /// Tabs whose title has every word come before ones that need the URL.
    nonisolated static func match(_ query: String, in tabs: [BrowserTab]) -> [BrowserTab] {
        let words = query.split(separator: " ").map { normalized(String($0)) }.filter { !$0.isEmpty }
        func hasAll(_ text: String) -> Bool {
            let text = normalized(text)
            return words.allSatisfy(text.contains)
        }
        let byTitle = tabs.filter { hasAll($0.title) }
        return byTitle + tabs.filter { !byTitle.contains($0) && hasAll($0.title + " " + $0.url) }
    }

    private static func running() -> [(id: String, name: String, kind: BrowserKind)] {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return installed().compactMap { url in
            guard let kind = kind(of: url).scripting, let id = Bundle(url: url)?.bundleIdentifier,
                  // Scripting a browser that isn't running would launch it.
                  !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
            return (id, InstalledApp(at: url).name, kind)
        }
        .sorted { ($0.id == front ? 0 : 1) < ($1.id == front ? 0 : 1) }
    }

    private static func openTabs() throws -> [BrowserTab] {
        let browsers = running()
        guard !browsers.isEmpty else { throw Failure.notFound("No supported browser is running") }
        var tabs: [BrowserTab] = [], failure: Error?
        for browser in browsers {
            do {
                let windows = try SystemActions.script(browser.kind.listScript(bundleID: browser.id))
                for window in windows.items where window.numberOfItems == 3 {
                    let titles = window.atIndex(2)?.items ?? [], urls = window.atIndex(3)?.items ?? []
                    for (index, pair) in zip(titles, urls).enumerated() {
                        tabs.append(BrowserTab(
                            browser: browser.name, bundleID: browser.id,
                            window: window.atIndex(1)?.stringValue ?? "", index: index + 1,
                            title: pair.0.stringValue ?? "", url: pair.1.stringValue ?? ""
                        ))
                    }
                }
            } catch {
                failure = error
            }
        }
        // One browser refusing shouldn't hide the others.
        if tabs.isEmpty, let failure { throw failure }
        return tabs
    }

    private static func shortURL(_ url: String) -> String {
        guard let parts = URL(string: url), let host = parts.host() else { return String(url.prefix(60)) }
        return String((host + parts.path()).prefix(60))
    }

    // MARK: - Links

    static func open(_ address: String) throws -> Output {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { throw Failure.usage("Which address? Try `scmd url github.com`") }
        let url: URL?
        if text.hasPrefix("/") || text.hasPrefix("~") {
            url = URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        } else {
            // "localhost:3000" has a colon but no scheme.
            let hasScheme = text.contains("://") || text.hasPrefix("mailto:")
            url = URL(string: hasScheme ? text : "https://" + text)
        }
        guard let url, NSWorkspace.shared.open(url) else { throw Failure.failed("Couldn't open \(text)") }
        return Output(text: "Opened \(text)", fields: ["url": url.absoluteString])
    }

    static func search(_ words: String) throws -> Output {
        guard !words.isEmpty else { throw Failure.usage("Search for what?") }
        let link = Library.links().first { normalized($0.name) == "search" } ?? Link.defaultSearch
        return try open(link.filled(with: words))
    }

    static func openLink(_ words: [String]) throws -> Output {
        guard !words.isEmpty else { throw Failure.usage("Which link? See `scmd links`") }
        let (link, text) = try Link.find(words, in: Library.links())
        return try open(link.filled(with: text))
    }
}

extension NSAppleEventDescriptor {
    var items: [NSAppleEventDescriptor] {
        numberOfItems > 0 ? (1...numberOfItems).compactMap { atIndex($0) } : []
    }
}
