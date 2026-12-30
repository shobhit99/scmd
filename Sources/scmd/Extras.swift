import AppKit
import CoreServices
import Vision

/// Settings panes, files, screenshots, definitions and Shortcuts.
@MainActor
enum Extras {
    // MARK: - System Settings

    /// Pane name to extension id. Read from macOS, so names follow the
    /// installed version and language.
    static func settingsPanes() -> [(name: String, id: String)] {
        let folder = "/System/Library/ExtensionKit/Extensions"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return files.compactMap { file in
            guard let bundle = Bundle(path: "\(folder)/\(file)"), let info = bundle.infoDictionary,
                  let kind = info["EXAppExtensionAttributes"] as? [String: Any],
                  kind["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui",
                  let id = bundle.bundleIdentifier else { return nil }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? info["CFBundleName"] as? String ?? id
            return (paneName(name), id)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Turns "SoftwareUpdateSettingsExtension" into "Software Update".
    nonisolated static func paneName(_ raw: String) -> String {
        if raw == "PowerPreferences" { return "Battery" }
        guard !raw.contains(" "), raw.hasSuffix("Extension") || raw.hasSuffix("Settings") else { return raw }
        return raw.replacing("Extension", with: "").replacing("Settings", with: "")
            .replacing(/([a-z])([A-Z])/) { "\($0.output.1) \($0.output.2)" }
    }

    static func openSettings(_ query: String) throws -> Output {
        let pane = query.isEmpty ? nil
            : try Apps.pick(query, from: settingsPanes(), name: \.name, what: "settings pane")
        let url = URL(string: "x-apple.systempreferences:" + (pane?.id ?? ""))!
        guard NSWorkspace.shared.open(url) else { throw Failure.failed("Couldn't open System Settings") }
        return Output(text: "Opened \(pane?.name ?? "System Settings")")
    }

    // MARK: - Files

    static func listFiles(_ query: String) throws -> Output {
        let files = try findFiles(query).prefix(25)
        return Output(
            text: files.isEmpty ? "No matching files" : files.joined(separator: "\n"),
            fields: ["files": Array(files)]
        )
    }

    static func openFile(_ query: String) throws -> Output {
        let isPath = query.hasPrefix("/") || query.hasPrefix("~")
        let path = isPath ? (query as NSString).expandingTildeInPath : try findFiles(query).first
        guard let path, FileManager.default.fileExists(atPath: path) else {
            throw Failure.notFound("No file matches \"\(query)\"")
        }
        guard NSWorkspace.shared.open(URL(fileURLWithPath: path)) else { throw Failure.failed("Couldn't open \(path)") }
        return Output(text: "Opened \(path)", fields: ["path": path])
    }

    /// Walks the home folder: exact names first, then the most recently
    /// changed. Spotlight would be faster, but on some Macs it finds nothing.
    private static func findFiles(_ query: String) throws -> [String] {
        guard !normalized(query).isEmpty else { throw Failure.usage("Which file?") }
        let wanted = normalized(query)
        let deadline = ContinuousClock.now + .seconds(3)
        var found: [(path: String, isExact: Bool, changed: Date)] = []
        var folders = [URL.homeDirectory]
        // Nearest folders first, so the time limit only cuts off deep ones.
        while !folders.isEmpty, ContinuousClock.now < deadline {
            var next: [URL] = []
            for folder in folders where ContinuousClock.now < deadline {
                let items = (try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey],
                    options: .skipsHiddenFiles
                )) ?? []
                for item in items {
                    let name = item.lastPathComponent
                    guard name != "Library" || folder != URL.homeDirectory, name != "node_modules" else { continue }
                    let values = try? item.resourceValues(
                        forKeys: [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
                    )
                    if values?.isDirectory == true, values?.isPackage != true { next.append(item) }
                    guard normalized(name).contains(wanted) else { continue }
                    let isExact = [name, item.deletingPathExtension().lastPathComponent]
                        .contains { normalized($0) == wanted }
                    found.append((item.path, isExact, values?.contentModificationDate ?? .distantPast))
                }
            }
            folders = next
        }
        return found.sorted { ($0.isExact ? 1 : 0, $0.changed) > ($1.isExact ? 1 : 0, $1.changed) }.map(\.path)
    }

    // MARK: - Screenshots

    /// `screencapture` flags. Everything but `save` goes to the clipboard.
    static func screenshot(_ words: [String]) throws -> Output {
        let shapes = ["area": ["-i"], "window": ["-iw"], "full": []]
        let shape = words.first ?? "area"
        if shape == "text", words.count == 1 { return try copyScreenText() }
        guard let flags = shapes[shape], words.count < 2 || words.dropFirst() == ["save"] else {
            throw Failure.usage("Use: scmd screenshot [area | window | full | text] [save]")
        }
        try requireScreenRecording()
        guard words.last == "save" else {
            try SystemActions.launch("/usr/sbin/screencapture", flags + ["-c"])
            return Output(text: "Screenshot copied")
        }
        let time = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: .current
        ))
        let path = NSHomeDirectory() + "/Desktop/Screenshot \(time).png"
        try SystemActions.launch("/usr/sbin/screencapture", flags + [path])
        // Pressing Escape exits normally without a file.
        guard FileManager.default.fileExists(atPath: path) else { throw Failure.failed("Screenshot cancelled") }
        return Output(text: "Saved \(path)", fields: ["path": path])
    }

    private static func copyScreenText() throws -> Output {
        try requireScreenRecording()
        let file = FileManager.default.temporaryDirectory.appending(path: "scmd-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try SystemActions.launch("/usr/sbin/screencapture", ["-i", file.path])
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.failed("Screenshot cancelled") }
        let request = VNRecognizeTextRequest()
        try VNImageRequestHandler(url: file).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        guard !text.isEmpty else { throw Failure.failed("No text found there") }
        Clipboard.write(text)
        return Output(text: "Copied: \(text)", fields: ["text": text])
    }

    private static func requireScreenRecording() throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw Failure.missing("Screen Recording")
        }
    }

    // MARK: - Words and Shortcuts

    static func define(_ word: String) throws -> Output {
        guard !word.isEmpty else { throw Failure.usage("Define what?") }
        let range = CFRange(location: 0, length: (word as NSString).length)
        guard let text = DCSCopyTextDefinition(nil, word as CFString, range)?.takeRetainedValue() as String? else {
            throw Failure.notFound("No definition for \"\(word)\"")
        }
        return Output(text: text)
    }

    static func shortcutNames() -> [String] {
        ((try? read("/usr/bin/shortcuts", ["list"])) ?? "").split(separator: "\n").map(String.init)
    }

    static func runShortcut(_ query: String) throws -> Output {
        let name = try Apps.pick(query, from: shortcutNames(), name: { $0 }, what: "shortcut")
        try SystemActions.launch("/usr/bin/shortcuts", ["run", name])
        return Output(text: "Ran \(name)")
    }

    private static func read(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
