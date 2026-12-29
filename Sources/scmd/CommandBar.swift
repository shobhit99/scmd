import AppKit
import Carbon.HIToolbox
import SwiftUI

/// An invisible text field behind one shortcut, for agents that can press
/// keys and type but can't run shell commands. It takes the same commands as
/// the CLI. Only errors ever appear on screen.
@MainActor
final class CommandBar: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = CommandBar()

    private let field = NSTextField()
    private lazy var input = makeInput()
    private lazy var notice = makePanel(takesKeys: false)
    private var isRunning = false
    private var closeInput: DispatchWorkItem?
    private var closeNotice: DispatchWorkItem?

    /// Runs until the process is stopped.
    static func run(visible: Bool) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.mainMenu = NSMenu()
        app.mainMenu?.addItem(editMenu())
        guard start(visible: visible) else {
            emit(Failure.failed("Control+Shift+Space is taken. Is scmd already running?"), json: false)
            exit(1)
        }
        if !AXIsProcessTrusted() { emit(Failure.accessibility, json: false) }
        print("scmd bar is running. Press Control+Shift+Space, type a command, press Return. Control+C stops it.")
        fflush(stdout)
        app.run()
        exit(0)
    }

    /// False when the shortcut is taken.
    static func start(visible: Bool) -> Bool {
        guard isOnlyBar(), registerShortcut() else { return false }
        shared.input.alphaValue = visible ? 1 : 0
        Clipboard.startRecording()
        return true
    }

    /// macOS lets two processes hold the same shortcut, and then every
    /// command would run twice. The lock goes away with the process.
    private static func isOnlyBar() -> Bool {
        let path = NSTemporaryDirectory() + "com.supercmd.scmd.bar.lock"
        let file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        return file < 0 || flock(file, LOCK_EX | LOCK_NB) == 0
    }

    // MARK: - Running a command

    /// Runs one line. Returns what went wrong, or nil.
    static func execute(_ line: String) async -> String? {
        do {
            var words = split(line)
            // Agents often type the command as they would in a terminal.
            if words.first == "scmd" { words.removeFirst() }
            let args = try Arguments(words)
            _ = try await Scmd.run(args)
            return nil
        } catch {
            return (error as? Failure)?.message ?? error.localizedDescription
        }
    }

    /// Splits on spaces, keeping quoted text together. A lone quote is just
    /// a character, as in `search 27" monitor`.
    nonisolated static func split(_ line: String) -> [String] {
        let quotes = "\"“”"
        guard line.filter(quotes.contains).count.isMultiple(of: 2) else {
            return line.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        var words: [String] = [], word = "", isQuoted = false, hasWord = false
        for character in line {
            if quotes.contains(character) {
                isQuoted.toggle()
                hasWord = true
            } else if character.isWhitespace, !isQuoted {
                if hasWord { words.append(word) }
                word = ""
                hasWord = false
            } else {
                word.append(character)
                hasWord = true
            }
        }
        if hasWord { words.append(word) }
        return words
    }

    private func submit() {
        let line = field.stringValue
        // Closed first, so the command acts on the window behind.
        input.orderOut(nil)
        guard !isRunning, !line.allSatisfy(\.isWhitespace) else { return }
        isRunning = true
        Task {
            let error = await Self.execute(line)
            isRunning = false
            if let error { show(error) }
        }
    }

    // MARK: - Input

    fileprivate func openInput() {
        notice.orderOut(nil)
        field.stringValue = ""
        input.setContentSize(input.contentView!.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            input.setFrameTopLeftPoint(NSPoint(x: screen.midX - input.frame.width / 2, y: screen.maxY - 40))
        }
        input.makeKeyAndOrderFront(nil)
        input.makeFirstResponder(field)
        // Smart dashes would turn `--id` into `—id`.
        if let editor = field.currentEditor() as? NSTextView {
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
        }
        waitForTyping()
    }

    /// An invisible field left open would swallow the person's own typing.
    private func waitForTyping() {
        closeInput?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.input.orderOut(nil) }
        closeInput = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    func controlTextDidChange(_ notification: Notification) {
        waitForTyping()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): submit()
        case #selector(NSResponder.cancelOperation(_:)): input.orderOut(nil)
        default: return false
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        input.orderOut(nil)
    }

    // MARK: - Errors

    /// Shows an error without taking focus or clicks, for long enough that an
    /// agent watching the screen can read it.
    private func show(_ message: String) {
        prepareNotice(message).orderFrontRegardless()
        closeNotice?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.notice.orderOut(nil) }
        closeNotice = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    /// Top right, clear of the agent's own controls at the top center.
    func prepareNotice(_ message: String) -> NSPanel {
        let content = NSHostingView(rootView: ErrorNotice(message: message))
        content.safeAreaRegions = []
        notice.contentView = content
        notice.setContentSize(content.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            notice.setFrameTopLeftPoint(NSPoint(x: screen.maxX - notice.frame.width - 16, y: screen.maxY - 16))
        }
        return notice
    }

    // MARK: - Panels

    private func makeInput() -> NSPanel {
        field.placeholderString = "scmd"
        field.font = .systemFont(ofSize: 20)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 760).isActive = true
        let stack = NSStackView(views: [field])
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        let panel = makePanel(takesKeys: true)
        panel.contentView = stack
        panel.delegate = self
        return panel
    }

    /// Nonactivating, so the app being worked on stays active.
    private func makePanel(takesKeys: Bool) -> NSPanel {
        let panel = Panel(
            contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.takesKeys = takesKeys
        panel.title = "scmd"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        return panel
    }

    private final class Panel: NSPanel {
        var takesKeys = false
        override var canBecomeKey: Bool { takesKeys }
    }

    // MARK: - Setup

    /// Paste and Select All only work in a text field through a menu.
    static func editMenu() -> NSMenuItem {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        return item
    }

    private static func registerShortcut() -> Bool {
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { CommandBar.shared.openInput() }
            return noErr
        }, 1, &pressed, nil, nil)
        var hotKey: EventHotKeyRef?
        return RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(controlKey | shiftKey),
            EventHotKeyID(signature: 0x73636D64, id: 1), GetApplicationEventTarget(), 0, &hotKey
        ) == noErr
    }
}
