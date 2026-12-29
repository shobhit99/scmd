import CoreGraphics

enum WindowTarget: Equatable {
    case frontmost
    case app(String)
    case id(CGWindowID)
}

struct Arguments {
    var words: [String] = []
    var json = false
    var confirmed = false
    var prompt = false
    var help = false
    var target = WindowTarget.frontmost

    /// Everything after the command.
    var rest: [String] { Array(words.dropFirst()) }
    var text: String { rest.joined(separator: " ") }

    init(_ raw: [String]) throws {
        var rest = raw[...]
        func value(for flag: String) throws -> String {
            guard let value = rest.popFirst() else { throw Failure.usage("\(flag) needs a value") }
            guard target == .frontmost else { throw Failure.usage("Use one of --id or --app, once") }
            return value
        }
        while let arg = rest.popFirst() {
            if arg != "--json", let command = words.first, Command.freeText.contains(command) {
                words.append(arg)
                continue
            }
            switch arg {
            case "--json": json = true
            case "--yes": confirmed = true
            case "--prompt": prompt = true
            case "--help", "-h": help = true
            case "--app": target = .app(try value(for: arg))
            case "--id":
                let text = try value(for: arg)
                guard let id = CGWindowID(text) else {
                    throw Failure.usage("--id needs a number from `scmd windows`, got \"\(text)\"")
                }
                target = .id(id)
            case _ where arg.hasPrefix("-"): throw Failure.usage("Unknown option \(arg)")
            default: words.append(arg)
            }
        }
        // A target on any other command would be silently ignored.
        if target != .frontmost, !["window", "menu", "menus"].contains(words.first) {
            throw Failure.usage("--id and --app only apply to windows and menus")
        }
    }
}

/// Folds "Top Left", "top-left" and "topLeft" to one key.
func normalized(_ name: String) -> String {
    name.lowercased().filter { $0.isLetter || $0.isNumber }
}

/// Whether a list filter keeps `text`. No filter keeps everything.
func matches(_ filter: String, _ text: String) -> Bool {
    let filter = normalized(filter)
    // Swift's `contains("")` is false.
    return filter.isEmpty || normalized(text).contains(filter)
}
