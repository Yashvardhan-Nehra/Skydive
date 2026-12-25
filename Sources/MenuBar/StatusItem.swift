import AppKit
import Core

/// The symbol in the menu bar.
final class StatusItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu: StatusMenu
    private var shown = (symbol: "", text: "")

    init(menu: StatusMenu) {
        self.menu = menu
        item.menu = NSMenu()
        item.menu?.delegate = menu
    }

    func show(_ panel: PanelModel) {
        let (symbol, text) = (panel.menuBarSymbol, "\(appName): \(panel.menuBarTitle)")
        guard shown != (symbol, text) else { return }
        shown = (symbol, text)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = text
    }
}

extension PanelModel {
    private var isAsking: Bool { if case .question = showing { true } else { false } }
    var menuBarSymbol: String { isAsking ? "questionmark.bubble.fill" : status.symbol }
    var menuBarTitle: String { isAsking ? "Waiting for your answer" : status.title }
}

/// Fills the menu each time it opens.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let panel: PanelModel
    private let settings: SettingsModel
    private let showSettings: () -> Void
    private let quit: () -> Void

    init(panel: PanelModel, settings: SettingsModel, showSettings: @escaping () -> Void, quit: @escaping () -> Void) {
        self.panel = panel
        self.settings = settings
        self.showSettings = showSettings
        self.quit = quit
    }

    func menuNeedsUpdate(_ menu: NSMenu) { menu.items = items() }

    func items() -> [NSMenuItem] {
        let hint = "Or hold \(settings.settings.holdKey.plainName) and speak"
        var items = [item("Type a request…", hint, canRun: panel.isFree, run: panel.openTypedRequest)]
        if panel.canStop { items.append(item("Stop", "Or press Esc", run: panel.stop)) }

        let missing = SetupItem.allCases.filter { $0.isUsed(in: settings.settings.mode) && settings.readiness[$0] != nil }
        if !missing.isEmpty { items += [NSMenuItem.separator(), NSMenuItem.sectionHeader(title: "Needs setup")] }
        for part in missing {
            items.append(item("Set up \(part.name)…", settings.readiness[part]) { [settings] in settings.fix(part) })
        }

        items += [NSMenuItem.separator(), NSMenuItem.sectionHeader(title: "Mode")]
        for mode in Mode.allCases {
            // Asking for consent would hide what a running task is doing.
            let choice = item(mode.title, mode.whatLeaves, canRun: mode.consent == nil || panel.isFree) { [weak self] in self?.choose(mode) }
            choice.state = mode == settings.settings.mode ? .on : .off
            items.append(choice)
        }

        items += [NSMenuItem.separator(), item("Settings…", key: ",", run: showSettings), item("Quit \(appName)", key: "q", run: quit)]
        return items
    }

    private func choose(_ mode: Mode) {
        guard mode != settings.settings.mode, let consent = mode.consent else { return settings.use(mode) }
        Task { if await panel.confirm(consent) { settings.use(mode) } }
    }

    private func item(_ title: String, _ subtitle: String? = nil, key: String = "", canRun: Bool = true,
                      run: @escaping () -> Void) -> NSMenuItem {
        let click = Click(run)
        // An item with no action is greyed out.
        let item = NSMenuItem(title: title, action: canRun ? #selector(Click.clicked) : nil, keyEquivalent: key)
        item.subtitle = subtitle
        item.target = click
        // The item does not keep its target alive.
        item.representedObject = click
        return item
    }

    private final class Click: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func clicked() { run() }
    }
}

extension NSMenu {
    /// Never seen in a menu bar app, but without it Command-V and the like do nothing in text fields.
    static var editing: NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        // The first menu belongs to the app itself.
        for submenu in [NSMenu(title: appName), edit] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
