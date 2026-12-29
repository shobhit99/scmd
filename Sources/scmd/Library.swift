import AppKit
import SQLite3

/// A saved address. `{query}` or `{argument}` marks where typed text goes.
struct Link: Codable, Equatable {
    var name: String
    var url: String

    static let defaultSearch = Link(name: "Search", url: "https://www.google.com/search?q={query}")
    static let defaults = [
        defaultSearch,
        Link(name: "Google", url: "https://www.google.com/search?q={query}"),
        Link(name: "YouTube", url: "https://www.youtube.com/results?search_query={query}"),
        Link(name: "GitHub", url: "https://github.com/search?q={query}"),
        Link(name: "Maps", url: "https://www.google.com/maps/search/{query}"),
        Link(name: "Wikipedia", url: "https://en.wikipedia.org/w/index.php?search={query}"),
        Link(name: "ChatGPT", url: "https://chatgpt.com/?q={query}"),
    ]

    /// Placeholders in order. A name used twice is one value.
    var arguments: [String] {
        var seen: [String] = []
        for match in url.matches(of: /\{(?:argument|query|selection)[^}]*\}/) where !seen.contains(String(match.output)) {
            seen.append(String(match.output))
        }
        return seen
    }

    /// "GitHub <text>", or just the name when it takes nothing.
    var usage: String {
        switch arguments.count {
        case 0: name
        case 1: "\(name) <text>"
        default: "\(name) <" + (1...arguments.count).map { "value \($0)" }.joined(separator: "> | <") + ">"
        }
    }

    /// Several placeholders take values separated by "|".
    func filled(with text: String) throws -> String {
        let names = arguments
        let values = names.count > 1
            ? text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            : [text].filter { !$0.isEmpty }
        guard values.count == names.count else {
            throw Failure.usage(
                names.isEmpty ? "\(name) takes no text"
                    : names.count == 1 ? "\(name) needs text after its name"
                    : "\(name) needs \(names.count) values separated by |"
            )
        }
        // `&` and `+` would change the address, so escape everything unusual.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        var result = url
        for (name, value) in zip(names, values) {
            result = result.replacing(name, with: value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return result
    }

    /// "github swift testing" is the GitHub link with "swift testing". The
    /// longest exact name wins; otherwise the words are a partial name.
    static func find(_ words: [String], in links: [Link]) throws -> (Link, String) {
        for count in stride(from: words.count, to: 0, by: -1) {
            let name = normalized(words.prefix(count).joined())
            if let link = links.first(where: { normalized($0.name) == name }) {
                return (link, words.dropFirst(count).joined(separator: " "))
            }
        }
        return (try Apps.pick(words.joined(separator: " "), from: links, name: \.name, what: "link"), "")
    }
}

struct Snippet: Codable, Equatable {
    var name: String
    var text: String

    func rendered(now: Date = .now, clipboard: String = "") -> String {
        text.replacing(/\{date[^}]*\}/, with: now.formatted(date: .abbreviated, time: .omitted))
            .replacing("{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacing("{clipboard}", with: clipboard)
            .replacing("{cursor}", with: "")
    }
}

/// Links, snippets and notes, kept as plain files in ~/.config/scmd so they
/// can be edited by hand.
@MainActor
enum Library {
    private static let folder = ProcessInfo.processInfo.environment["SCMD_HOME"].map { URL(fileURLWithPath: $0) }
        ?? URL.homeDirectory.appending(path: ".config/scmd")
    private static let notesFolder = folder.appending(path: "notes")

    // MARK: - Links and snippets

    static func links() -> [Link] {
        let saved: [Link] = load("links.json")
        return saved + Link.defaults.filter { item in !saved.contains { normalized($0.name) == normalized(item.name) } }
    }

    static func listLinks() -> Output {
        let links = links()
        return Output(
            text: links.map(\.usage).joined(separator: "\n"),
            fields: ["links": links.map { ["name": $0.name, "url": $0.url] }]
        )
    }

    static func addLink(_ words: [String]) throws -> Output {
        guard words.count >= 2, let url = words.last else {
            throw Failure.usage("Use: scmd link-add <name> <address>")
        }
        let link = Link(name: words.dropLast().joined(separator: " "), url: url)
        try save(replacing(link, in: load("links.json"), name: \.name), as: "links.json")
        return Output(text: "Saved link \(link.name)")
    }

    static func listSnippets(matching query: String) -> Output {
        let snippets = (load("snippets.json") as [Snippet])
            .filter { matches(query, $0.name + " " + $0.text) }
        return Output(
            text: snippets.isEmpty ? "No snippets" : snippets.map(\.name).joined(separator: "\n"),
            fields: ["snippets": snippets.map { ["name": $0.name, "text": $0.text] }]
        )
    }

    static func copySnippet(_ query: String) throws -> Output {
        let snippet = try Apps.pick(query, from: load("snippets.json") as [Snippet], name: \.name, what: "snippet")
        copy(snippet.rendered(clipboard: NSPasteboard.general.string(forType: .string) ?? ""))
        return Output(text: "Copied \(snippet.name)")
    }

    static func addSnippet(_ words: String) throws -> Output {
        let (name, text) = try nameAndText(words, usage: "scmd snippet-add <name> | <text>")
        try save(replacing(Snippet(name: name, text: text), in: load("snippets.json"), name: \.name),
                 as: "snippets.json")
        return Output(text: "Saved snippet \(name)")
    }

    // MARK: - Notes

    private struct Note {
        let url: URL
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// Newest first.
    private static func notes() -> [Note] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: notesFolder, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        return files.filter { $0.pathExtension == "md" }.sorted { date($0) > date($1) }.map(Note.init)
    }

    static func listNotes(matching query: String) -> Output {
        let found = notes().filter {
            matches(query, $0.name) || matches(query, (try? String(contentsOf: $0.url, encoding: .utf8)) ?? "")
        }
        return Output(
            text: found.isEmpty ? "No matching notes" : found.map(\.name).joined(separator: "\n"),
            fields: ["notes": found.map { ["name": $0.name, "path": $0.url.path] }]
        )
    }

    static func readNote(_ query: String) throws -> Output {
        let note = try Apps.pick(query, from: notes(), name: \.name, what: "note")
        return Output(text: try String(contentsOf: note.url, encoding: .utf8), fields: ["path": note.url.path])
    }

    static func openNote(_ query: String) throws -> Output {
        let note = try Apps.pick(query, from: notes(), name: \.name, what: "note")
        guard NSWorkspace.shared.open(note.url) else { throw Failure.failed("Couldn't open \(note.name)") }
        return Output(text: "Opened \(note.name)")
    }

    static func addNote(_ text: String) throws -> Output {
        guard !text.isEmpty else { throw Failure.usage("What should the note say?") }
        let url = try write(note: text)
        return Output(text: "Saved note \(url.deletingPathExtension().lastPathComponent)", fields: ["path": url.path])
    }

    static func appendNote(_ words: String) throws -> Output {
        let (name, text) = try nameAndText(words, usage: "scmd note-append <name> | <text>")
        let note = try Apps.pick(name, from: notes(), name: \.name, what: "note")
        let old = try String(contentsOf: note.url, encoding: .utf8)
        try (old + (old.hasSuffix("\n") ? "" : "\n") + text + "\n")
            .write(to: note.url, atomically: true, encoding: .utf8)
        return Output(text: "Added to \(note.name)")
    }

    /// A note is named after its first line. Never overwrites another note.
    @discardableResult
    private static func write(note text: String) throws -> URL {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? "Note"
        let name = String(firstLine.replacing(/[\/:#*`\\]/, with: " ")
            .split(separator: " ").joined(separator: " ").prefix(60))
        try FileManager.default.createDirectory(at: notesFolder, withIntermediateDirectories: true)
        for number in 1... {
            let suffix = number == 1 ? "" : " \(number)"
            let url = notesFolder.appending(path: (name.isEmpty ? "Note" : name) + suffix + ".md")
            if let existing = try? String(contentsOf: url, encoding: .utf8) {
                if existing == text + "\n" { return url }
                continue
            }
            try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        fatalError("unreachable")
    }

    // MARK: - Import

    /// Copies quick links, snippets, notes and the default search engine out
    /// of SuperCmd, which is only read. Safe to run again.
    static func importFromSuperCmd() throws -> Output {
        let path = URL.homeDirectory
            .appending(path: "Library/Application Support/com.supercmd.SuperCmd/Clipboard.store").path
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw Failure.notFound("SuperCmd's data isn't on this Mac")
        }
        func rows(_ query: String) throws -> [[String]] {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
                throw Failure.failed("This version of SuperCmd stores its data differently")
            }
            var found: [[String]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                found.append((0..<sqlite3_column_count(statement)).map {
                    sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? ""
                })
            }
            return found
        }

        var links = try rows("SELECT ZNAME, ZLINK FROM ZQUICKLINK").map { Link(name: $0[0], url: $0[1]) }
        let domain = "com.supercmd.SuperCmd" as CFString
        if let template = CFPreferencesCopyAppValue("settings.webSearch.customURLTemplate" as CFString, domain) as? String,
           CFPreferencesCopyAppValue("settings.webSearch.engine" as CFString, domain) as? String == "custom",
           template.contains("{query}") {
            links.append(Link(name: "Search", url: template))
        }
        let snippets = try rows("SELECT ZNAME, ZCONTENT FROM ZSNIPPET").map { Snippet(name: $0[0], text: $0[1]) }
        let notes = try rows("SELECT ZBODY FROM ZNOTE ORDER BY ZUPDATEDAT").map { $0[0] }
            .filter { !$0.allSatisfy(\.isWhitespace) }

        let oldLinks: [Link] = load("links.json"), oldSnippets: [Snippet] = load("snippets.json")
        let newLinks = adding(links, to: oldLinks, name: \.name), newSnippets = adding(snippets, to: oldSnippets, name: \.name)
        try save(newLinks, as: "links.json")
        try save(newSnippets, as: "snippets.json")
        let oldNotes = self.notes().count
        for note in notes { try write(note: note) }
        return Output(text: "Added \(newLinks.count - oldLinks.count) links, "
            + "\(newSnippets.count - oldSnippets.count) snippets and \(self.notes().count - oldNotes) notes")
    }

    /// Skips exact repeats. A different item under a taken name is numbered.
    nonisolated static func adding<T: Equatable>(
        _ new: [T], to old: [T], name: WritableKeyPath<T, String>
    ) -> [T] {
        new.reduce(into: old) { all, item in
            for number in 1... {
                var candidate = item
                if number > 1 { candidate[keyPath: name] += " \(number)" }
                if all.contains(candidate) { return }
                let key = normalized(candidate[keyPath: name])
                if !all.contains(where: { normalized($0[keyPath: name]) == key }) { return all.append(candidate) }
            }
        }
    }

    // MARK: - Helpers

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    nonisolated static func nameAndText(_ words: String, usage: String) throws -> (String, String) {
        let parts = words.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts.contains("") else { throw Failure.usage("Use: \(usage)") }
        return (parts[0], parts[1])
    }

    private static func replacing<T>(_ item: T, in items: [T], name: (T) -> String) -> [T] {
        items.filter { normalized(name($0)) != normalized(name(item)) } + [item]
    }

    private static func load<T: Decodable>(_ file: String) -> [T] {
        guard let data = try? Data(contentsOf: folder.appending(path: file)) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    private static func save<T: Codable>(_ items: [T], as file: String) throws {
        let url = folder.appending(path: file)
        // A hand-edited file with a typo reads as empty; don't replace it.
        if let data = try? Data(contentsOf: url), (try? JSONDecoder().decode([T].self, from: data)) == nil {
            throw Failure.failed("\(url.path) isn't valid JSON. Fix it first")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(items).write(to: url, options: .atomic)
    }
}
