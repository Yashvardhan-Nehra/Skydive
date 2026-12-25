import Core
import CoreGraphics
import Foundation
@testable import MacControl

// Nothing in these tests reads or touches the real screen.

/// A made-up element that notes what it is asked and told to do.
final class FakeElement: UIElement {
    var facts: Facts
    var children: [FakeElement]
    var possibleActions: [String]
    var problem: MacError?
    /// What it says yes to and then does not do.
    var ignored: Set<Attribute> = []
    var asked: [Attribute] = []
    var done: [String] = []
    var whenActedOn: () -> Void = {}
    var whenRead: () -> Void = {}
    weak var parent: FakeElement?

    init(_ role: String, _ frame: CGRect, _ facts: Facts = [:], actions: [String] = [], _ children: [FakeElement] = []) {
        self.facts = facts.merging([.role: role, .position: frame.origin, .size: frame.size]) { $1 }
        self.children = children
        possibleActions = actions
        for child in children { child.parent = self }
    }

    var key: AnyHashable { ObjectIdentifier(self) }
    var everything: [FakeElement] { [self] + children.flatMap(\.everything) }

    func read(_ attributes: [Attribute]) throws -> Facts {
        asked += attributes
        if let problem { throw problem }
        defer { whenRead() }
        var facts = facts
        facts[.children] = children as [any UIElement]
        facts[.parent] = parent
        return facts.filter { attributes.contains($0.key) }
    }
    func text(in range: NSRange) throws -> String? {
        (facts[.value] as? NSString)?.substring(with: range)
    }
    func element(at point: CGPoint) throws -> (any UIElement)? {
        everything.last { $0.facts.frame.contains(point) }
    }
    func actions() throws -> [String] { possibleActions }
    func perform(_ action: String) throws -> Bool { done.append(action); whenActedOn(); return true }
    func set(_ attribute: Attribute, to value: Any) throws {
        done.append(attribute.rawValue)
        if ignored.contains(attribute) { return }
        if attribute == .selectedText { facts[.value] = (facts[.value] as? String ?? "") + (value as! String) } else { facts[attribute] = value }
        whenActedOn()
    }
}

func at(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 20) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }

func text(_ text: String, _ frame: CGRect) -> FakeElement { FakeElement("AXStaticText", frame, [.value: text]) }
func link(_ title: String, _ frame: CGRect) -> FakeElement { FakeElement("AXLink", frame, [.title: title], actions: ["AXPress"]) }
func button(_ title: String, _ frame: CGRect) -> FakeElement { FakeElement("AXButton", frame, [.title: title], actions: ["AXPress"]) }
func group(_ frame: CGRect, _ children: FakeElement...) -> FakeElement { FakeElement("AXGroup", frame, children) }
func web(_ children: FakeElement...) -> FakeElement { FakeElement("AXWebArea", at(0, 0, 1000, 800), [.loaded: true], children) }

/// An app with one window of 1000 by 800 points.
func app(_ children: FakeElement...) -> FakeElement {
    app(window: FakeElement("AXWindow", at(0, 0, 1000, 800), [.title: "Window", .subrole: "AXStandardWindow"], children))
}
func app(window: FakeElement, behind: [FakeElement] = []) -> FakeElement {
    FakeElement("AXApplication", .zero, [.focusedWindow: window, .mainWindow: behind.last ?? window, .windows: [window] + behind as [any UIElement]], [window] + behind)
}

extension FakeElement {
    convenience init(_ role: String, _ frame: CGRect, _ children: [FakeElement]) { self.init(role, frame, [:], children) }
}

let notes = RunningApp(pid: 1, name: "Notes", bundleID: "com.example.notes", url: URL(filePath: "/nowhere/Notes.app"))
let chrome = RunningApp(pid: 2, name: "Google Chrome", bundleID: "com.google.Chrome", url: URL(filePath: "/nowhere/Google Chrome.app"))
let safari = RunningApp(pid: 3, name: "Safari", bundleID: "com.apple.Safari", url: URL(filePath: "/nowhere/Safari.app"))

/// A made-up Mac. Its clock only moves when someone waits, and everything that would have an effect is written down.
final class FakeMachine: Machine, @unchecked Sendable {
    var front: RunningApp?
    var root: FakeElement
    var choices: [AppChoice] = []
    var isAllowed = true
    var maySendEvents = true
    var menus: [CGRect] = []
    var lines: [TextLine]?
    var board = Keyboard(map: KeyMap(typed: americanKeys))
    var panel = CGRect.null
    var log: [String] = []
    /// Called with the time that has passed, after every wait.
    var whenWaiting: (Duration) -> Void = { _ in }
    /// Called before every event is written down.
    var whenSending: () -> Void = {}

    let start = ContinuousClock.now
    var now: ContinuousClock.Instant
    var passed: Duration { now - start }

    init(_ front: RunningApp? = notes, _ root: FakeElement) {
        self.front = front
        self.root = root
        now = start
    }

    func sleep(for time: Duration) async throws {
        try Task.checkCancellation()
        now += time
        whenWaiting(passed)
    }
    func frontApp() -> RunningApp? { front }
    func apps() -> [AppChoice] { choices }
    func open(_ app: URL) async throws -> RunningApp {
        write("open \(app.lastPathComponent)")
        return RunningApp(pid: 9, name: app.deletingPathExtension().lastPathComponent, bundleID: "opened", url: app)
    }
    func open(_ page: URL, in browser: URL?) async throws -> RunningApp {
        write("open \(page) in \(browser?.lastPathComponent ?? "default browser")")
        return front!
    }
    func mayControl(_ app: RunningApp) -> Bool { isAllowed }
    func element(for app: RunningApp) -> any UIElement { root }
    func openMenus(of app: RunningApp) -> [CGRect] { menus }
    func textLines(of app: RunningApp, in window: CGRect) async throws -> [TextLine]? { lines }
    func keyboard() async -> Keyboard { board }
    func press(_ stroke: KeyStroke, in app: RunningApp) throws {
        try send("press " + (stroke.modifiers.map(\.rawValue).sorted() + [String(stroke.code)]).joined(separator: "+"))
    }
    func type(_ text: String) throws { try send("type \(text)") }
    var pointer: CGPoint { CGPoint(x: 7, y: 7) }
    func movePointer(to point: CGPoint) throws { try send("move \(Int(point.x)),\(Int(point.y))") }
    func click(at point: CGPoint) throws { try send("click \(Int(point.x)),\(Int(point.y))") }
    func scroll(at point: CGPoint, up: Int, left: Int) throws { try send("scroll \(up),\(left)") }
    func isCovered(_ point: CGPoint, in app: RunningApp) -> Bool { panel.contains(point) }
    func letClicksThroughPanel(_ goThrough: Bool) async { write(goThrough ? "panel lets clicks through" : "panel takes clicks") }
    func copy(_ text: String) { write("copy \(text)") }

    private func send(_ line: String) throws {
        guard maySendEvents else { throw MacError.controlNotAllowed }
        write(line)
    }
    private func write(_ line: String) {
        whenSending()
        log.append(line)
    }
    /// All pieces of typed text put together.
    var typed: String { log.filter { $0.hasPrefix("type ") }.map { $0.dropFirst(5) }.joined() }
}

/// A few keys of an American keyboard.
func americanKeys(_ code: UInt16, _ held: Set<KeyCombo.Modifier>) -> String? {
    let keys: [UInt16: (String, String)] = [0x00: ("a", "A"), 0x08: ("c", "C"), 0x11: ("t", "T"), 0x12: ("1", "!"), 0x18: ("=", "+"), 0x2C: ("/", "?")]
    guard !held.contains(.option), let (plain, shifted) = keys[code] else { return nil }
    return held.contains(.shift) && !held.contains(.command) ? shifted : plain
}

func labels(_ items: [Item]) -> [String] { items.map(\.label) }
