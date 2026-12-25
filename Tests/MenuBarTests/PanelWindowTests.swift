import AppKit
import Core
import Testing
@testable import MenuBar

/// Stands in for the real panel, so that nothing appears on screen.
private final class PretendPanel: FloatingPanel {
    private(set) var isUp = false
    private(set) var hasKeyboard = false
    override var isVisible: Bool { isUp }
    override var isKeyWindow: Bool { hasKeyboard }
    override func orderFrontRegardless() { isUp = true }
    override func orderOut(_ sender: Any?) { (isUp, hasKeyboard) = (false, false) }
    override func makeKey() { hasKeyboard = canBecomeKey }
    func loseKeyboard() { hasKeyboard = false }
}

@MainActor private struct Setup {
    let panel: PanelModel
    let window: PretendPanel
    let controller: PanelWindow

    init(panel: PanelModel = makePanel(), secondsSinceKeyPress: Double = 60) {
        _ = NSApplication.shared
        self.panel = panel
        let window = PretendPanel()
        let controller = PanelWindow(model: panel, settings: SettingsModel(settings: AppSettings(), actions: .nothing), window: window, moves: false,
                                     secondsSinceKeyPress: { secondsSinceKeyPress })
        panel.changed = { controller.update() }
        (self.window, self.controller) = (window, controller)
    }
}

@MainActor struct Keyboard {
    @Test func staysWithTheOtherAppWhileWorkingAndConfirming() async throws {
        let setup = Setup()
        #expect(setup.window.styleMask.contains(.nonactivatingPanel))
        for status in [AppStatus.listening(partialText: "hi"), .readingScreen(appName: "Finder"), .thinking(modelName: "m", leavesMac: false), .acting("Press cmd+t")] {
            setup.panel.status = status
            #expect(setup.window.isUp && !setup.window.canBecomeKey && !setup.window.hasKeyboard)
        }
        let answer = Task { await setup.panel.confirm(send) }
        await until { setup.panel.showing == .question(.confirm(send)) }
        #expect(setup.window.isUp && !setup.window.canBecomeKey && !setup.window.hasKeyboard)
        setup.panel.agree()
        #expect(try await result(of: answer))
    }

    @Test func isBackBeforeATypedRequestRuns() {
        var window: PretendPanel?
        var hadItWhenRun: Bool?
        let setup = Setup(panel: makePanel(run: { _ in hadItWhenRun = window?.hasKeyboard }))
        window = setup.window
        // Twice, because the second time once failed to take the keyboard.
        for _ in 1...2 {
            setup.panel.openTypedRequest()
            #expect(setup.window.hasKeyboard)
            setup.panel.draft = "scroll down"
            setup.panel.submit()
            #expect(hadItWhenRun == false)
            #expect(!setup.window.isUp)
        }
    }

    @Test func comesBackWhenATypedRequestIsOpenedAgain() {
        let setup = Setup()
        setup.panel.openTypedRequest()
        setup.panel.draft = "open Not"
        setup.window.loseKeyboard()
        setup.panel.openTypedRequest()
        #expect(setup.window.hasKeyboard && setup.window.isUp)
        #expect(setup.panel.draft == "open Not")
        #expect(setup.window.firstResponder is NSTextView)
    }

    @Test func isBackBeforeATaskGoesOnWithAnAnswer() async throws {
        let setup = Setup()
        setup.panel.status = .thinking(modelName: "m", leavesMac: false)
        let task = Task {
            let answer = await setup.panel.ask(which)
            return (answer, setup.window.hasKeyboard)
        }
        await until { setup.window.hasKeyboard }
        setup.panel.draft = "Priya Nair"
        setup.panel.submit()
        let (answer, hadItAfterwards) = try await result(of: task)
        #expect(answer == "Priya Nair")
        #expect(!hadItAfterwards)
        #expect(setup.window.isUp && !setup.window.canBecomeKey)
    }

    @Test func isNotTakenFromSomeoneWhoIsTyping() async throws {
        let setup = Setup(secondsSinceKeyPress: 0.3)
        let task = Task { await setup.panel.ask(which) }
        await until { setup.panel.showing == .question(.ask(which)) }
        #expect(setup.window.isUp && !setup.window.hasKeyboard)
        // A click on the field may still take it.
        #expect(setup.window.canBecomeKey)
        setup.panel.dismissAll()
        #expect(try await result(of: task) == nil)
    }

    @Test func cursorIsInTheField() {
        let setup = Setup()
        setup.panel.openTypedRequest()
        let editor = setup.window.firstResponder as? NSTextView
        #expect(editor?.isFieldEditor == true)
        editor?.insertText("open Notes", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(setup.panel.draft == "open Notes")
    }
}

@MainActor struct Place {
    @Test func panelIsLargeEnoughWhenATaskStartsAtOnce() {
        var app: PanelModel?
        let setup = Setup(panel: makePanel(run: { _ in app?.status = .acting("Open Notes") }))
        app = setup.panel
        setup.panel.openTypedRequest()
        setup.panel.draft = "open Notes"
        setup.panel.submit()
        let height = setup.window.frame.height
        setup.panel.changed()
        #expect(setup.panel.heard == "open Notes" && setup.window.frame.height == height)
    }

    @Test(.enabled(if: NSScreen.main != nil)) func hangsUnderTheMenuBarAndGrowsDown() throws {
        let setup = Setup()
        let screen = try #require(NSScreen.main)
        setup.panel.status = .listening(partialText: "")
        let small = setup.window.frame
        setup.panel.status = .listening(partialText: String(repeating: "and then some more ", count: 10))
        let large = setup.window.frame
        #expect(large.height > small.height)
        // So Stop, in the top corner, stays where it is.
        #expect(large.maxY == small.maxY && large.midX == small.midX)
        #expect(screen.visibleFrame.contains(large) && screen.visibleFrame.maxY - large.maxY < 40)
        #expect(large.maxY <= screen.frame.maxY - screen.safeAreaInsets.top)
        #expect(abs(large.midX - screen.frame.midX) <= 1)
        setup.panel.status = .acting("Click")
        #expect(setup.window.frame.maxY == small.maxY && setup.window.frame.height < large.height)
    }

    @Test func textFillsThePanelExactly() throws {
        let setup = Setup()
        for status in [AppStatus.listening(partialText: String(repeating: "more words ", count: 20)), .acting("Click"), .done(String(repeating: "A long answer. ", count: 60))] {
            setup.panel.status = status
            let text = try #require(setup.window.contentView?.subviews.last)
            #expect(text.frame == NSRect(origin: .zero, size: setup.window.frame.size))
        }
    }

    @Test func hugeQuestionStillFitsOnASmallScreen() async throws {
        let setup = Setup()
        setup.panel.status = .listening(partialText: String(repeating: "word ", count: 500))
        setup.panel.status = .acting("Type")
        let endless = Confirmation(title: String(repeating: "title ", count: 500), detail: String(repeating: "detail\n", count: 500), confirmLabel: "Send")
        let task = Task { await setup.panel.confirm(endless) }
        await until { setup.panel.showing == .question(.confirm(endless)) }
        #expect(setup.window.frame.height < 560)
        setup.panel.decline()
        #expect(try await result(of: task) == false)
    }
}
