import Core
import Foundation
@testable import MacControl
import Testing

private let names = ["Google Chrome", "Google Chrome Canary", "Visual Studio Code", "System Settings", "Calculator", "Calendar", "Notes", "Microsoft PowerPoint",
                     "TextEdit", "zoom.us", "Xcode", "Café Timer"]

@Test(arguments: [("chrome", "Google Chrome"), ("Google Chrome.", "Google Chrome"), ("vs code", "Visual Studio Code"), ("VSCode", "Visual Studio Code"),
                  ("system settings", "System Settings"), ("the calculator app", "Calculator"), ("calendar", "Calendar"), ("text edit", "TextEdit"),
                  ("power point", "Microsoft PowerPoint"), ("zoom", "zoom.us"), ("cafe", "Café Timer"), ("canary", "Google Chrome Canary")])
func appsAreFoundByLooseNames(spoken: String, name: String) {
    #expect(AppMatcher.best(for: spoken, in: names.map { AppChoice(names: [$0], url: URL(filePath: "/")) })?.names == [name])
}

@Test(arguments: ["instagram", "x", "", "the", "code studio", "chromecast"])
func otherNamesFindNoApp(spoken: String) {
    #expect(AppMatcher.best(for: spoken, in: names.map { AppChoice(names: [$0], url: URL(filePath: "/")) }) == nil)
}

@Test func aRunningAppWinsUnlessAnotherHasTheExactName() {
    let running = AppChoice(names: ["Google Chrome Canary"], url: URL(filePath: "/b"), isRunning: true)
    let stopped = AppChoice(names: ["Google Chrome"], url: URL(filePath: "/a"))
    #expect(AppMatcher.best(for: "chrome", in: [stopped, running])?.url == running.url)
    #expect(AppMatcher.best(for: "google chrome", in: [stopped, running])?.url == stopped.url)
    // One app may go by several names.
    #expect(AppMatcher.best(for: "system settings", in: [AppChoice(names: ["Systemeinstellungen", "System Settings"], url: URL(filePath: "/c"))]) != nil)
}

@Test func appsAreFoundInFoldersOneLevelDown() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "MacControlTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    for path in ["One.app/Contents/Inner.app", "Tools/Two.app", "Tools/More/Three.app", "Read me"] {
        try FileManager.default.createDirectory(at: folder.appending(path: path), withIntermediateDirectories: true)
    }
    #expect(AppMatcher.apps(in: [folder, folder.appending(path: "Missing")]).compactMap(\.names.first).sorted() == ["One", "Two"])
}

// MARK: Keys

@Test func keysAreFoundOnTheLayoutInUse() {
    let american = KeyMap(typed: americanKeys)
    #expect(american.stroke(for: KeyCombo("cmd+t")!) == KeyStroke(code: 0x11, modifiers: [.command]))
    #expect(american.stroke(for: KeyCombo("cmd+shift+t")!) == KeyStroke(code: 0x11, modifiers: [.command, .shift]))
    #expect(american.stroke(for: KeyCombo("cmd+plus")!) == KeyStroke(code: 0x18, modifiers: [.command, .shift]))
    #expect(american.stroke(for: KeyCombo("?")!) == KeyStroke(code: 0x2C, modifiers: [.shift]))
    #expect(american.stroke(for: KeyCombo("ctrl+tab")!) == KeyStroke(code: 0x30, modifiers: [.control]))
    #expect(american.stroke(for: KeyCombo("é")!) == nil)

    // French: A and Q change places, and digits need Shift.
    let french = KeyMap { code, held in
        [0x00: "q", 0x0C: "a", 0x12: held.contains(.shift) ? "1" : "&"][code]
    }
    #expect(french.stroke(for: KeyCombo("cmd+a")!) == KeyStroke(code: 0x0C, modifiers: [.command]))
    #expect(french.stroke(for: KeyCombo("1")!) == KeyStroke(code: 0x12, modifiers: [.shift]))

    // Russian: only Command brings out Latin letters.
    let russian = KeyMap { code, held in code == 0x08 ? (held.contains(.command) ? "c" : "с") : nil }
    #expect(russian.stroke(for: KeyCombo("cmd+c")!) == KeyStroke(code: 0x08, modifiers: [.command]))
    #expect(russian.stroke(for: KeyCombo("ctrl+c")!) == KeyStroke(code: 0x08, modifiers: [.control]))
}

@Test func everySpecialKeyHasItsOwnCode() {
    let map = KeyMap { _, _ in nil }
    #expect(Set(KeyCombo.SpecialKey.allCases.compactMap { map.stroke(for: KeyCombo([], .special($0)))?.code }).count == KeyCombo.SpecialKey.allCases.count)
}
