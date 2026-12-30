import Foundation

/// The custom instructions for an agent that can only use the keyboard.
/// Nothing here depends on the Mac it runs on, so one copy can be shared.
@MainActor
enum Instructions {
    static func text() -> String {
        let commands = Command.groups.compactMap { group in
            let lines = group.commands.filter { !$0.isLookup }.map { "  \($0.usageLine): \($0.summary)" }
            return group.name == "scmd" || lines.isEmpty ? nil : ([group.name] + lines).joined(separator: "\n")
        }.joined(separator: "\n")
        let system = SystemAction.allCases.filter { !$0.needsConfirmation }.map(\.rawValue)
        let risky = SystemAction.allCases.filter(\.needsConfirmation).map(\.rawValue)

        return """
        This Mac has scmd, which does things instantly from typed commands. Use it first for anything it covers. Don't use Cmd+Tab, the Dock, Spotlight, menus or window dragging for those things.

        HOW TO RUN A COMMAND
        Press Control+Shift+Space, type the command, press Return, all in one go. The field is invisible, so nothing appears while you type. Don't wait for it or look for it.
        To run several commands, repeat all three steps for each one.
        If nothing appears afterwards, the command worked. If it failed, a small black box titled "scmd error" appears at the top right for a few seconds and says why. If it lists several names, run the command again with the full name you want.
        scmd knows which apps and tabs this Mac has, so you don't need to find out first. Use the name I say.

        PICKING A COMMAND
        "Open X", "go to X", "switch to X": open X. It works out whether X is an app, an open tab or a web address. If it finds nothing and X is a website, use url with the full address.
        "The browser": open browser. It opens whichever browser is the default.
        "The tab with X": tab X
        "Google X", "look up X", "find the best X": search X
        "Search YouTube for X": link YouTube X
        Something inside the active app, such as a new tab, export or zoom: menu, with the item's name as the app shows it, such as menu New Tab. The start of the name is enough.
        Two windows of one app: click the one you want, then run the window command.
        After copy, press Cmd+V to paste.

        COMMANDS
        \(commands)

        WINDOW ACTIONS
        \(WindowAction.allCases.map(\.rawValue).joined(separator: ", "))
        They act on the active window unless you add --app.

        SYSTEM ACTIONS
        \(system.joined(separator: ", "))
        These need --yes, such as system restart --yes: \(risky.joined(separator: ", ")). Only run one if I ask for exactly that.
        """
    }
}
