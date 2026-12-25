import Core
import CoreGraphics
import Foundation

/// The Mac itself, as far as this part needs it. Tests use a made-up one and never touch the real screen.
protocol Machine: Sendable {
    var now: ContinuousClock.Instant { get }
    func sleep(for time: Duration) async throws

    func frontApp() -> RunningApp?
    func apps() -> [AppChoice]
    /// Returns when the app runs, which may be before it is in front.
    func open(_ app: URL) async throws -> RunningApp
    /// Uses the default browser if `browser` is nil.
    func open(_ page: URL, in browser: URL?) async throws -> RunningApp

    /// The person can change this at any time, so ask before every action.
    func mayControl(_ app: RunningApp) -> Bool
    func element(for app: RunningApp) -> any UIElement
    func openMenus(of app: RunningApp) -> [CGRect]
    /// Finds text in a picture of the window. Nil without the permission to take one.
    func textLines(of app: RunningApp, in window: CGRect) async throws -> [TextLine]?

    /// False if the person allowed only some apps. macOS then drops all keys, clicks and scrolling without a word.
    var maySendEvents: Bool { get }
    func keyboard() async -> Keyboard
    func press(_ stroke: KeyStroke, in app: RunningApp) throws
    func type(_ text: String) throws
    var pointer: CGPoint { get }
    func movePointer(to point: CGPoint) throws
    func click(at point: CGPoint) throws
    /// Positive numbers show what is further up and further left.
    func scroll(at point: CGPoint, up: Int, left: Int) throws
    /// True where a window of this app itself, such as its floating panel, lies on top of the other app.
    func isCovered(_ point: CGPoint, in app: RunningApp) -> Bool
    /// While true, clicks go through this app's own windows to whatever is below.
    func letClicksThroughPanel(_ goThrough: Bool) async
    func copy(_ text: String)
}

struct RunningApp: Equatable, Sendable {
    var pid: pid_t
    var name: String
    var bundleID: String
    var url: URL?

    var identity: AppIdentity { AppIdentity(name: name, bundleID: bundleID) }

    private static let otherBrowsers = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.",
                                        "org.mozilla.firefox", "org.mozilla.nightly", "app.zen-browser.zen", "org.chromium.Chromium",
                                        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.openai.atlas", "ai.perplexity.comet",
                                        "com.duckduckgo.macos.browser", "com.kagi.kagimacOS"]

    private var isSafari: Bool { bundleID.hasPrefix("com.apple.Safari") }
    private var isElectron: Bool {
        url.map { FileManager.default.fileExists(atPath: $0.appending(path: "Contents/Frameworks/Electron Framework.framework").path) } ?? false
    }
    var isBrowser: Bool { isSafari || Self.otherBrowsers.contains(where: bundleID.hasPrefix) }
    /// A site that was installed as an app looks like its browser, but does not open other pages.
    var isWebApp: Bool { isBrowser && (bundleID.contains(".app.") || bundleID.contains(".WebApp.")) }
    var showsWebPages: Bool { isBrowser || isElectron }
    /// All but Safari describe their pages only after this is turned on.
    var pageSwitch: Attribute? { isSafari ? nil : isBrowser ? .enhancedInterface : isElectron ? .manualAccessibility : nil }
}

struct Keyboard: Sendable {
    var map: KeyMap
    /// macOS guards the keyboard while the cursor is in a password field.
    var isGuarded = false
    /// True while a field in this app's own panel gets the keys.
    var belongsToPanel = false
}
