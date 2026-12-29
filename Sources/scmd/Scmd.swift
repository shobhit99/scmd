import AppKit

@main
@MainActor
enum Scmd {
    // Not `async`: the bar needs AppKit's event loop, and tasks on the main
    // actor would never run inside an async `main` that doesn't return.
    static func main() {
        let raw = Array(CommandLine.arguments.dropFirst())
        // launchd starts apps opened from Finder, the Dock or `open`.
        if raw.isEmpty, getppid() == 1, Bundle.main.bundlePath.hasSuffix(".app") { SetupApp.run() }
        Identity.adopt()
        if raw.first == "bar", raw.dropFirst().allSatisfy({ $0 == "--visible" }) {
            CommandBar.run(visible: raw.count > 1)
        }
        Task {
            do {
                let args = try Arguments(raw)
                emit(try await run(args), json: args.json)
                exit(0)
            } catch {
                let failure = error as? Failure ?? .failed(error.localizedDescription)
                emit(failure, json: raw.contains("--json"))
                exit(failure.exitCode)
            }
        }
        while true { CFRunLoopRun() }
    }

    static func run(_ args: Arguments) async throws -> Output {
        guard let name = args.words.first, !args.help else { return Output(text: usage) }
        guard let command = Command.named(name) else {
            throw Failure.usage("Unknown command \"\(name)\". See `scmd help`")
        }
        guard !command.arguments.isEmpty || args.rest.isEmpty else {
            throw Failure.usage("`\(name)` takes no arguments")
        }
        return try await command.run(args)
    }

    static func actionList() -> Output {
        Output(
            text: "window: " + WindowAction.allCases.map(\.rawValue).joined(separator: ", ")
                + "\n\nsystem: " + SystemAction.allCases.map {
                    $0.needsConfirmation ? "\($0.rawValue) --yes" : $0.rawValue
                }.joined(separator: ", "),
            fields: [
                "window": WindowAction.allCases.map(\.rawValue),
                "system": SystemAction.allCases.map {
                    ["name": $0.rawValue, "needsConfirmation": $0.needsConfirmation] as [String: Any]
                },
            ]
        )
    }

    static var usage: String {
        let width = 46
        let groups = Command.groups.map { group in
            group.name.uppercased() + "\n" + group.commands.map {
                let line = "  scmd \($0.usageLine)"
                return line + String(repeating: " ", count: max(2, width - line.count)) + $0.summary
            }.joined(separator: "\n")
        }
        return """
        scmd: control macOS from the command line

        \(groups.joined(separator: "\n\n"))
          scmd bar [--visible]                          Take commands behind Control+Shift+Space

        OPTIONS
          --json   One JSON object on stdout
          --id N   Target the window with this id, from `scmd windows`
          --app X  Target this running app
          --yes    Confirm an action that can lose work

        EXIT CODES
          0 done   1 failed   2 bad usage   3 not found or ambiguous   4 permission missing
        """
    }
}
