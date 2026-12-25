import Core
import CoreGraphics
import Dispatch
import Foundation

/// Reads the app in front and acts on it.
public actor Mac: MacControlling {
    /// Questions to other apps block, so they get a thread of their own.
    private let queue = DispatchSerialQueue(label: "MacControl", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    let machine: any Machine
    /// What the numbers of the latest snapshot stand for, and where its window was.
    var latest: (id: UUID, app: RunningApp, frame: CGRect, items: [Item])?

    /// How long a new window may take after the last action. Zero once the screen was read again.
    var patience = Duration.zero
    private var lastLook: Look?

    public init() { self.init(machine: RealMachine()) }
    init(machine: any Machine) { self.machine = machine }

    public func frontWindow() throws -> FrontWindow { try describe(frontApp()) }

    public func readScreen() async throws -> ScreenSnapshot {
        for _ in 0..<3 {
            let app = try await settle()
            var window = try describe(app)
            let end = machine.now + .milliseconds(400)
            var reading = try ScreenReader.read(machine.element(for: app), menus: machine.openMenus(of: app)) { [machine] in machine.now >= end }
            // A page that can't be named can't be checked either, not even in a picture.
            if app.isBrowser, window.url == nil, reading.pages.contains(nil) { throw MacError.addressHidden }
            let mayTakePicture = !app.isBrowser || window.url != nil || !reading.pages.isEmpty

            var source = ScreenSnapshot.Source.accessibility
            // Fewer than the buttons of the window itself and a handful more, in a window that is not just a small dialog.
            if mayTakePicture, reading.items.count < 8, reading.frame.width * reading.frame.height > 100_000,
               let lines = try? await machine.textLines(of: app, in: reading.frame), reading.add(lines) {
                source = .textRecognition
            }
            try Task.checkCancellation()
            // A page that came in meanwhile may be private, so its text must not go under the old address.
            guard try describe(app) == window else { continue }
            for page in reading.pages.compactMap(\.self) where page != window.url && !window.otherPages.contains(page) { window.otherPages.append(page) }

            let elements = reading.items.enumerated().map { index, item in
                ScreenElement(id: ElementID(index + 1), role: item.role, label: item.label, value: item.value,
                              frame: item.frame, isEnabled: item.isEnabled, isFocused: item.isFocused)
            }
            let snapshot = ScreenSnapshot(window: window, title: reading.title, elements: elements, source: source, isCutShort: reading.isCutShort)
            latest = (snapshot.id, app, reading.frame, reading.items)
            return snapshot
        }
        throw MacError.failed("The page keeps changing. Try again when it has loaded.")
    }

    func frontApp() throws -> RunningApp {
        guard let app = machine.frontApp() else { throw MacError.nothingInFront }
        return app
    }

    // MARK: The page address

    private func describe(_ app: RunningApp) throws -> FrontWindow {
        FrontWindow(app: app.identity, url: app.isBrowser ? try pageAddress(in: machine.element(for: app)) : nil)
    }

    /// Asks for nothing but the address and, if the window does not know it, where on the screen the page is.
    private func pageAddress(in app: any UIElement) throws -> URL? {
        // The page behind a bubble or dialog is read as well, so its address counts first.
        for window in try ScreenReader.frontWindows(of: app).reversed() {
            if let address = try window.read([.document])[.document] as? String, let url = URL(string: address) { return url }
            if let url = try find(["AXWebArea"], in: window)?.read([.url])[.url] as? URL { return url }
        }
        return nil
    }

    /// Follows the boxes in the middle of the window down to the first with one of these roles.
    func find(_ roles: Set<String>, in window: any UIElement) throws -> (any UIElement)? {
        let start = try window.read([.position, .size, .children])
        let middle = CGPoint(x: start.frame.midX, y: start.frame.midY)
        var queue = start.elements(.children)[...]
        for _ in 0..<300 {
            guard let element = queue.popFirst() else { break }
            guard let facts = try? element.read([.role, .position, .size, .children]) else { continue }
            guard facts.frame.isEmpty || facts.frame.contains(middle) else { continue }
            if roles.contains(facts.role) { return element }
            queue += facts.elements(.children)
        }
        return nil
    }

    // MARK: Waiting for the screen to settle

    /// Enough to notice that something moves, without reading any text of the page.
    private struct Look: Equatable {
        var pid: pid_t
        var title: String?
        var frame = CGRect.zero
        var isLoading = false
        var spots: [CGRect?] = []
    }

    /// Waits until two looks agree, for up to about 2 seconds. Returns the app that is in front by then.
    private func settle() async throws -> RunningApp {
        try await waitForContents()
        let start = machine.now
        var last: Look?
        var agreeing = 0
        while true {
            let app = try frontApp()
            let waited = machine.now - start
            let pause = Duration.milliseconds(last == nil ? 60 : 150)
            do {
                let look = try look(at: app)
                agreeing = look == last ? agreeing + 1 : 0
                last = look
                // What an action does may take a moment to show.
                let mayStillChange = patience > .zero && look == lastLook && waited < .milliseconds(400)
                // Some pages never say that they are done, so stillness counts after a while.
                if waited >= .seconds(2) || agreeing >= (look.isLoading ? 4 : 1) && !mayStillChange {
                    (lastLook, patience) = (look, .zero)
                    return app
                }
            } catch let error as MacError where error != .controlNotAllowed && waited < .seconds(2) {
                // The window closed just now, or the app is busy.
                last = nil
            }
            try await machine.sleep(for: pause)
        }
    }

    /// Waits for a window if one may still open, and for the pages of an app that describes them only when asked.
    private func waitForContents() async throws {
        let start = machine.now
        var limit = patience
        var hasAsked = false
        while true {
            let app = try frontApp()
            let waited = machine.now - start
            do {
                let element = machine.element(for: app)
                let windows = try ScreenReader.frontWindows(of: element)
                if !windows.isEmpty {
                    func showsPage(_ window: any UIElement) throws -> Bool {
                        try find(["AXWebArea"], in: window)?.read([.children]).elements(.children).isEmpty == false
                    }
                    guard let pageSwitch = app.pageSwitch, try !windows.contains(where: showsPage) else { return }
                    if !hasAsked {
                        (hasAsked, limit) = (true, waited + .seconds(5))
                        // Chrome also takes a question for its role as a sign that someone is reading.
                        _ = try element.read([.role])
                        try element.set(pageSwitch, to: true)
                    }
                }
            } catch let error as MacError where error != .controlNotAllowed {
                // The app is still starting, or busy.
            }
            guard waited < limit else { return }
            try await machine.sleep(for: .milliseconds(100))
        }
    }

    private func look(at app: RunningApp) throws -> Look {
        let element = machine.element(for: app)
        guard let window = try ScreenReader.frontWindows(of: element).first else { return Look(pid: app.pid) }
        let facts = try window.read([.title, .position, .size])
        var look = Look(pid: app.pid, title: facts.text(.title), frame: facts.frame)
        if app.showsWebPages, let page = try find(["AXWebArea"], in: window)?.read([.loaded, .busy]) {
            look.isLoading = page.flag(.loaded) == false || page.flag(.busy) == true
        }
        look.spots = (0..<9).map { spot in
            let point = CGPoint(x: facts.frame.minX + facts.frame.width * (0.2 + 0.3 * Double(spot % 3)),
                                y: facts.frame.minY + facts.frame.height * (0.2 + 0.3 * Double(spot / 3)))
            return try? element.element(at: point)?.read([.position, .size]).frame
        }
        return look
    }
}
