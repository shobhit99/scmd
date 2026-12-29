import AppKit

/// Everything scmd can do. The CLI, the bar, the help text and the agent
/// instructions are all built from this list.
@MainActor
struct Command {
    let group: String
    let name: String
    let arguments: String
    let summary: String
    /// The answer is the point. Left out of the agent instructions, because
    /// the bar shows only errors.
    var isLookup = false
    let run: @MainActor (Arguments) async throws -> Output

    static let all: [Command] = [
        Command(group: "This Mac", name: "context", arguments: "",
                summary: "Show the default browser, installed apps by kind, saved links and shortcuts",
                isLookup: true) { _ in Context.output() },

        Command(group: "Apps", name: "open", arguments: "<anything>",
                summary: "Open an app, or else an open tab, saved link or web address with that name. "
                    + "`open browser` is the default browser") { try await Context.open($0.text) },
        Command(group: "Apps", name: "quit", arguments: "<app>", summary: "Quit an app") { try Apps.quit($0.text) },
        Command(group: "Apps", name: "hide", arguments: "<app>", summary: "Hide an app") { try Apps.hide($0.text) },
        Command(group: "Apps", name: "running", arguments: "", summary: "List open apps", isLookup: true) { _ in
            Apps.listRunning()
        },
        Command(group: "Apps", name: "apps", arguments: "[words]", summary: "List installed apps", isLookup: true) {
            Apps.list(matching: $0.text)
        },

        Command(group: "Browser tabs", name: "tab", arguments: "<words>",
                summary: "Switch to the open tab whose title or address has these words") {
            try Browser.switchTab(to: $0.text)
        },
        Command(group: "Browser tabs", name: "tabs", arguments: "[words]", summary: "List open tabs", isLookup: true) {
            try Browser.listTabs(matching: $0.text)
        },

        Command(group: "Web and links", name: "search", arguments: "<words>",
                summary: "Search the web in the default browser") { try Browser.search($0.text) },
        Command(group: "Web and links", name: "url", arguments: "<address>", summary: "Open a web address") {
            try Browser.open($0.text)
        },
        Command(group: "Web and links", name: "link", arguments: "<name> [text]",
                summary: "Open a saved link. Separate several values with |") { try Browser.openLink($0.rest) },
        Command(group: "Web and links", name: "links", arguments: "", summary: "List saved links", isLookup: true) { _ in
            Library.listLinks()
        },
        Command(group: "Web and links", name: "link-add", arguments: "<name> <address>",
                summary: "Save a link. {query} marks where text goes") { try Library.addLink($0.rest) },

        Command(group: "Menus of the active app", name: "menu", arguments: "<item> [--app X]",
                summary: "Run a menu bar command, such as `menu New Window` or `menu File > Export`") {
            try await Menus.press($0.text, in: $0.target)
        },
        Command(group: "Menus of the active app", name: "menus", arguments: "[words] [--app X]",
                summary: "List what the app can do from its menus", isLookup: true) {
            try Menus.list(matching: $0.text, in: $0.target)
        },

        Command(group: "Windows", name: "window", arguments: "<action> [--app X]",
                summary: "Move or resize a window") {
            guard !$0.text.isEmpty else { throw Failure.usage("Which window action? See `scmd actions`") }
            guard let action = WindowAction(name: $0.text) else {
                throw Failure.usage("Unknown window action \"\($0.text)\". See `scmd actions`")
            }
            return try await Windows.perform(action, on: $0.target)
        },
        Command(group: "Windows", name: "windows", arguments: "", summary: "List windows with ids, front to back",
                isLookup: true) { _ in try Windows.list() },
        Command(group: "Windows", name: "desktop", arguments: "<next | previous>", summary: "Switch desktop (Space)") {
            switch $0.text {
            case "next": try await Spaces.move(.next)
            case "previous": try await Spaces.move(.previous)
            default: throw Failure.usage("Use: scmd desktop <next | previous>")
            }
        },

        Command(group: "Sound and system", name: "volume", arguments: "<up | down | mute | unmute | 0-100>",
                summary: "Change the volume") { try SystemActions.volume($0.rest) },
        Command(group: "Sound and system", name: "system", arguments: "<action> [--yes]", summary: "Run a system action") {
            guard !$0.text.isEmpty else { throw Failure.usage("Which system action? See `scmd actions`") }
            guard let action = SystemAction(name: $0.text) else {
                throw Failure.usage("Unknown system action \"\($0.text)\". See `scmd actions`")
            }
            guard $0.confirmed || !action.needsConfirmation else {
                throw Failure.usage("\"\(action.rawValue)\" can lose work. Add --yes to run it")
            }
            return try await SystemActions.perform(action)
        },
        Command(group: "Sound and system", name: "settings", arguments: "[pane]", summary: "Open System Settings") {
            try Extras.openSettings($0.text)
        },
        Command(group: "Sound and system", name: "shortcut", arguments: "<name>", summary: "Run an Apple Shortcut") {
            try Extras.runShortcut($0.text)
        },

        Command(group: "Clipboard, snippets and notes", name: "copy", arguments: "<number | words>",
                summary: "Copy something from the clipboard history again. 1 is the newest") { try Clipboard.copy($0.text) },
        Command(group: "Clipboard, snippets and notes", name: "snippet", arguments: "<name>",
                summary: "Copy a snippet") { try Library.copySnippet($0.text) },
        Command(group: "Clipboard, snippets and notes", name: "snippets", arguments: "[words]",
                summary: "List snippets", isLookup: true) { Library.listSnippets(matching: $0.text) },
        Command(group: "Clipboard, snippets and notes", name: "snippet-add", arguments: "<name> | <text>",
                summary: "Save a snippet") { try Library.addSnippet($0.text) },
        Command(group: "Clipboard, snippets and notes", name: "note", arguments: "<text>", summary: "Save a new note") {
            try Library.addNote($0.text)
        },
        Command(group: "Clipboard, snippets and notes", name: "notes", arguments: "[words]",
                summary: "Find notes by name or content", isLookup: true) { Library.listNotes(matching: $0.text) },
        Command(group: "Clipboard, snippets and notes", name: "note-read", arguments: "<name>",
                summary: "Show a note", isLookup: true) { try Library.readNote($0.text) },
        Command(group: "Clipboard, snippets and notes", name: "note-open", arguments: "<name>",
                summary: "Open a note in the default editor") { try Library.openNote($0.text) },
        Command(group: "Clipboard, snippets and notes", name: "note-append", arguments: "<name> | <text>",
                summary: "Add to a note") { try Library.appendNote($0.text) },

        Command(group: "Files and screen", name: "file", arguments: "<name | path>",
                summary: "Open the best matching file or folder") { try Extras.openFile($0.text) },
        Command(group: "Files and screen", name: "files", arguments: "<words>", summary: "Find files by name",
                isLookup: true) { try Extras.listFiles($0.text) },
        Command(group: "Files and screen", name: "screenshot", arguments: "[area | window | full | text] [save]",
                summary: "Copy a screenshot, or the text in an area. `save` puts it on the Desktop") {
            try Extras.screenshot($0.rest)
        },
        Command(group: "Files and screen", name: "define", arguments: "<word>", summary: "Look up a word",
                isLookup: true) { try Extras.define($0.text) },

        Command(group: "scmd", name: "actions", arguments: "", summary: "List window and system actions",
                isLookup: true) { _ in Scmd.actionList() },
        Command(group: "scmd", name: "instructions", arguments: "",
                summary: "Print instructions for an agent that types into the bar") { _ in Output(text: Instructions.text()) },
        Command(group: "scmd", name: "import-supercmd", arguments: "",
                summary: "Copy quick links, snippets and notes from SuperCmd") { _ in try Library.importFromSuperCmd() },
        Command(group: "scmd", name: "doctor", arguments: "[--prompt]", summary: "Check permissions, or ask for them",
                isLookup: true) { await Doctor.check(prompt: $0.prompt) },
        Command(group: "scmd", name: "help", arguments: "", summary: "Show this help", isLookup: true) { _ in
            Output(text: Scmd.usage)
        },
    ]

    static func named(_ name: String) -> Command? { all.first { $0.name == name } }

    /// The rest of the line is the user's own words, so dashes in it aren't
    /// options.
    nonisolated static let freeText: Set<String> = [
        "search", "url", "link", "link-add", "snippet-add", "note", "note-append", "define", "tab", "tabs",
    ]

    var usageLine: String { arguments.isEmpty ? name : "\(name) \(arguments)" }

    /// Commands grouped in the order they're declared.
    static var groups: [(name: String, commands: [Command])] {
        all.reduce(into: []) { groups, command in
            if groups.last?.name == command.group { groups[groups.count - 1].commands.append(command) }
            else { groups.append((command.group, [command])) }
        }
    }
}
