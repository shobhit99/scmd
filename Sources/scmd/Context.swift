import Foundation

/// What differs from one Mac to the next. Looked up when asked, so the agent
/// instructions can be the same for everyone.
@MainActor
enum Context {
    static func output() -> Output {
        let browser = Apps.defaultBrowser()?.name ?? "none"
        let kinds = Apps.byKind()
        let shortcuts = Extras.shortcutNames()
        var lines = ["Default browser: \(browser)"]
        lines += kinds.map { "\($0.name): " + $0.apps.map(\.name).joined(separator: ", ") }
        if !shortcuts.isEmpty { lines.append("Shortcuts: " + shortcuts.joined(separator: ", ")) }
        return Output(text: lines.joined(separator: "\n"), fields: [
            "defaultBrowser": browser,
            "apps": kinds.flatMap { kind in kind.apps.map { ["name": $0.name, "kind": kind.name] } },
            "shortcuts": shortcuts,
        ])
    }

    /// Finds what a name means here, so the caller doesn't have to know
    /// whether it's an app or a site.
    static func open(_ query: String) async throws -> Output {
        do {
            return try await Apps.open(query)
        } catch let failure as Failure {
            // Several apps match: that needs a better name, not a website.
            guard case .notFound(_, let candidates) = failure, candidates.isEmpty else { throw failure }
        }
        // A browser that can't be read shouldn't stop the other lookups.
        if let output = try? Browser.switchTab(to: query) { return output }
        let words = query.split(separator: " ").map(String.init)
        if words.count > 1, let site = Site.named(words[0]) {
            return try Browser.open(site.url(searching: words.dropFirst().joined(separator: " ")))
        }
        if looksLikeAddress(query) { return try Browser.open(query) }
        throw Failure.notFound("No app or open tab matches \"\(query)\"")
    }

    nonisolated static func looksLikeAddress(_ text: String) -> Bool {
        text.contains("://") || text.wholeMatch(of: /[\w\-]+(\.[\w\-]+)*\.[A-Za-z]{2,}(:\d+)?(\/\S*)?/) != nil
    }
}
