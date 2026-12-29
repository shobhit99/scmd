import AppKit
import Testing
@testable import scmd

@Suite struct ArgumentTests {
    @Test func collectsWordsAndFlagsInAnyOrder() throws {
        let args = try Arguments(["--json", "window", "top", "--id", "42", "left"])
        #expect(args.words == ["window", "top", "left"])
        #expect(args.json)
        #expect(args.target == .id(42))
    }

    @Test(arguments: [
        ["window", "left", "--id"], ["window", "left", "--id", "abc"], ["window", "--nope"],
        ["window", "left", "--id", "1", "--app", "Safari"], ["open", "Safari", "--app", "Notes"],
    ])
    func rejectsBadFlags(_ raw: [String]) {
        #expect(throws: Failure.self) { try Arguments(raw) }
    }
}

@Suite struct SetupTests {
    @Test func automationNeedsEveryRunningAppAllowed() {
        #expect(Doctor.overall([.allowed, .notRunning]) == .allowed)
        #expect(Doctor.overall([.allowed, .notAsked]) == .missing)
        #expect(Doctor.overall([.allowed, .notAsked, .denied]) == .denied)
        #expect(Doctor.overall([.notRunning]) == .missing)
    }

    @MainActor @Test func windowFitsThePageAndIsCentered() throws {
        let window = SetupApp.makeWindow(Onboarding(page: .start))
        window.layoutIfNeeded()
        #expect(window.frame.size == CGSize(width: 560, height: 420))
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
        let screen = try #require(NSScreen.main)
        #expect(abs(window.frame.midX - screen.visibleFrame.midX) < 2)
    }

    @MainActor @Test func menuBarItemsAllDoSomething() {
        let items = SetupApp().statusMenu().items.filter { !$0.isSeparatorItem }
        #expect(items.map(\.title) == ["Open Onboarding", "Check for Updates…", "Website", "GitHub", "Quit scmd"])
        #expect(items[2...3].allSatisfy { $0.representedObject is URL })
        #expect(AgentMark.menuBarImage().isTemplate)
    }

    @MainActor @Test func readyWithoutTheOptionalPermission() {
        let setup = Onboarding(page: .permissions)
        setup.statuses = [.accessibility: .allowed, .automation: .missing]
        #expect(!setup.isReady)
        setup.statuses[.automation] = .allowed
        #expect(setup.isReady)
    }
}

@Suite struct NameTests {
    @Test func acceptsShortSpokenAndCamelCaseNames() {
        #expect(WindowAction(name: "left") == .leftHalf)
        #expect(WindowAction(name: "Top Left") == .topLeft)
        #expect(WindowAction(name: "firstTwoThirds") == .firstTwoThirds)
        #expect(WindowAction(name: "sideways") == nil)
        #expect(SystemAction(name: "dark mode") == .toggleAppearance)
        #expect(SystemAction(name: "shutdown") == .shutDown)
    }

    @Test func everyListedNameParsesBackToItself() {
        for action in WindowAction.allCases { #expect(WindowAction(name: action.rawValue) == action) }
        for action in SystemAction.allCases { #expect(SystemAction(name: action.rawValue) == action) }
    }

    @Test func destructiveActionsNeedConfirmation() {
        let gated = SystemAction.allCases.filter(\.needsConfirmation)
        #expect(Set(gated) == [.emptyTrash, .quitAll, .quitOthers, .logOut, .restart, .shutDown])
    }

    @Test func volumeWords() throws {
        #expect(try SystemActions.VolumeChange([]) == .read)
        #expect(try SystemActions.VolumeChange(["down"]) == .step(-5))
        #expect(try SystemActions.VolumeChange(["40%"]) == .level(40))
        #expect(throws: Failure.self) { try SystemActions.VolumeChange(["101"]) }
        #expect(throws: Failure.self) { try SystemActions.VolumeChange(["up", "10"]) }
    }
}

@Suite struct AppMatchTests {
    let apps = ["Google Chrome", "Notes", "Notability", "Safari", "Safari Technology Preview"]

    func pick(_ query: String) throws -> String {
        try Apps.pick(query, from: apps, name: { $0 }, what: "app")
    }

    @Test func exactBeatsPrefixAndLaterWordsMatch() throws {
        #expect(try pick("safari") == "Safari")
        #expect(try pick("chrome") == "Google Chrome")
    }

    @Test func tiesAreReportedNotGuessed() {
        #expect { try pick("not") } throws: {
            guard case .notFound(_, let candidates)? = $0 as? Failure else { return false }
            return candidates == ["Notability", "Notes"]
        }
        #expect(throws: Failure.self) { try pick("zzz") }
        #expect(throws: Failure.self) { try pick("!!") }
    }
}

@Suite struct GeometryTests {
    // Offset origin, so a formula that forgets the screen's position fails.
    let visible = CGRect(x: 100, y: 50, width: 1200, height: 800)
    let current = CGRect(x: 200, y: 100, width: 400, height: 300)

    func frame(_ action: WindowAction) -> CGRect? { action.frame(current: current, visible: visible) }

    @Test func tiles() {
        #expect(frame(.leftHalf) == CGRect(x: 100, y: 50, width: 600, height: 800))
        #expect(frame(.topLeft) == CGRect(x: 100, y: 450, width: 600, height: 400))
        #expect(frame(.bottomRight) == CGRect(x: 700, y: 50, width: 600, height: 400))
        #expect(frame(.lastThird) == CGRect(x: 900, y: 50, width: 400, height: 800))
        #expect(frame(.centerTwoThirds) == CGRect(x: 300, y: 50, width: 800, height: 800))
        #expect(frame(.lastTwoThirds) == CGRect(x: 500, y: 50, width: 800, height: 800))
    }

    @Test func centerKeepsSizeAndMovesKeepScreenDirections() {
        #expect(frame(.center) == CGRect(x: 500, y: 300, width: 400, height: 300))
        // Cocoa y grows up.
        #expect(frame(.moveUp)?.minY == 130)
        #expect(frame(.moveRight)?.minX == 230)
    }

    @Test func displayMoveScalesAndStaysInside() {
        let target = CGRect(x: 1300, y: 0, width: 600, height: 400)
        let moved = WindowAction.displayMoveFrame(current: current, from: visible, to: target)
        #expect(moved == CGRect(x: 1350, y: 25, width: 200, height: 150))
        let huge = WindowAction.displayMoveFrame(current: visible.insetBy(dx: -50, dy: -50), from: visible, to: target)
        #expect(target.contains(huge))
    }
}

@MainActor
@Suite struct CommandBarTests {
    @Test func splitsLikeAShellButToleratesLoneQuotes() {
        #expect(CommandBar.split("  window  top-left --id 12 ") == ["window", "top-left", "--id", "12"])
        #expect(CommandBar.split("window left --app \"Google Chrome\"")
            == ["window", "left", "--app", "Google Chrome"])
        #expect(CommandBar.split("open “Visual Studio Code”") == ["open", "Visual Studio Code"])
        #expect(CommandBar.split("search 27\" monitor") == ["search", "27\"", "monitor"])
    }

    @Test func showsErrorsOnly() async {
        #expect(await CommandBar.execute("scmd nope")?.hasPrefix("Unknown command \"nope\"") == true)
        #expect(await CommandBar.execute("system quit-all")?.contains("--yes") == true)
        #expect(await CommandBar.execute("links extra") != nil)
        #expect(await CommandBar.execute("help") == nil)
        #expect(await CommandBar.execute("instructions") == nil)
    }

    @Test func errorNoticeSitsTopRightAndNeverTakesFocus() throws {
        let notice = CommandBar.shared.prepareNotice("No app matches \"figmaa\"")
        notice.layoutIfNeeded()
        let screen = try #require(NSScreen.main).visibleFrame
        #expect(notice.frame.width == 400)
        #expect((50...120).contains(notice.frame.height))
        #expect(notice.frame.maxX == screen.maxX - 16)
        #expect(notice.frame.maxY == screen.maxY - 16)
        #expect(!notice.canBecomeKey)
    }

    @Test func instructionsLeaveOutCommandsThatOnlyAnswer() {
        let text = Instructions.text()
        #expect(text.contains("  open <anything>:"))
        for command in Command.all where command.isLookup {
            #expect(!text.contains("  \(command.usageLine):"))
        }
    }

    @Test func freeTextKeepsDashes() throws {
        let args = try Arguments(["search", "c++", "--version", "-O2", "--json"])
        #expect(args.text == "c++ --version -O2")
        #expect(args.json)
    }

    @Test func commandNamesAreUnique() {
        #expect(Set(Command.all.map(\.name)).count == Command.all.count)
        #expect(Command.freeText.allSatisfy { Command.named($0) != nil })
    }
}

@Suite struct LinkTests {
    let links = [
        Link(name: "GitHub", url: "https://github.com/search?q={query}"),
        Link(name: "GitHub Issues", url: "https://github.com/issues"),
        Link(name: "Route", url: "https://maps.test/{argument name=\"from\"}/{argument name=\"to\"}"),
    ]

    @Test func longestNameWinsAndTheRestIsText() throws {
        #expect(try Link.find(["github", "swift", "testing"], in: links) == (links[0], "swift testing"))
        #expect(try Link.find(["GitHub", "issues"], in: links) == (links[1], ""))
        #expect(try Link.find(["rou"], in: links) == (links[2], ""))
    }

    @Test func fillsAndEscapes() throws {
        #expect(try links[0].filled(with: "AT&T c++") == "https://github.com/search?q=AT%26T%20c%2B%2B")
        #expect(try links[2].filled(with: "New York | Boston") == "https://maps.test/New%20York/Boston")
        #expect(throws: Failure.self) { try links[0].filled(with: "") }
        #expect(throws: Failure.self) { try links[1].filled(with: "extra") }
        #expect(throws: Failure.self) { try links[2].filled(with: "only one") }
    }

    @Test func importKeepsBothOfTwoLinksWithOneNameAndCanRepeat() {
        let new = [Link(name: "Docs", url: "a"), Link(name: "docs", url: "b"), Link(name: "Docs", url: "a")]
        let once = Library.adding(new, to: [], name: \.name)
        #expect(once.map(\.name) == ["Docs", "docs 2"])
        #expect(Library.adding(new, to: once, name: \.name) == once)
    }

    @Test func snippetPlaceholders() {
        #expect(Snippet(name: "a", text: "Hi {clipboard}{cursor}!").rendered(clipboard: "Sam") == "Hi Sam!")
        #expect(throws: Failure.self) { try Library.nameAndText("no separator", usage: "") }
    }
}

@Suite struct TabTests {
    func tab(_ title: String, _ url: String) -> BrowserTab {
        BrowserTab(browser: "B", bundleID: "b", window: "1", index: 1, title: title, url: url)
    }

    @Test func titleMatchesComeBeforeAddressMatches() {
        let tabs = [tab("Inbox", "https://mail.google.com"), tab("Google Docs", "https://docs.google.com"),
                    tab("Pull requests", "https://github.com/pulls")]
        #expect(Browser.match("google", in: tabs).map(\.title) == ["Google Docs", "Inbox"])
        #expect(Browser.match("github pull", in: tabs).map(\.title) == ["Pull requests"])
        #expect(Browser.match("nothing", in: tabs).isEmpty)
    }
}

@Suite struct SmallPieceTests {
    @Test func addressesAreToldApartFromNames() {
        for text in ["github.com", "docs.swift.org/index.html", "example.com:8080/a", "http://localhost"] {
            #expect(Context.looksLikeAddress(text))
        }
        for text in ["github", "best pizza", "v2.0", "hello there.com ok"] { #expect(!Context.looksLikeAddress(text)) }
    }

    @Test func clipboardHistoryDropsRepeatsAndBlanks() {
        #expect(Clipboard.remembering("b", in: ["a", "b"]) == ["b", "a"])
        #expect(Clipboard.remembering("  \n", in: ["a"]) == ["a"])
        #expect(Clipboard.remembering("x", in: (1...100).map(String.init)).count == 100)
    }

    @Test func settingsPaneNames() {
        #expect(Extras.paneName("SoftwareUpdateSettingsExtension") == "Software Update")
        #expect(Extras.paneName("PowerPreferences") == "Battery")
        #expect(Extras.paneName("Desktop & Dock") == "Desktop & Dock")
    }

    @Test func titleBarGrabAvoidsControls() {
        let window = CGRect(x: 100, y: 50, width: 400, height: 300)
        let lights = [CGRect(x: 108, y: 62, width: 14, height: 14)]
        #expect(Spaces.grabPoint(in: window, avoiding: lights) == CGPoint(x: 130, y: 55))
        let tabs = [CGRect(x: 100, y: 50, width: 300, height: 40)]
        #expect(Spaces.grabPoint(in: window, avoiding: tabs) == CGPoint(x: 448, y: 55))
        #expect(Spaces.grabPoint(in: window, avoiding: [window]) == nil)
    }
}
