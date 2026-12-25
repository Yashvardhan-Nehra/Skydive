import Core
import Foundation
import Safety
import Testing

@Test(arguments: [
    app("Passwords", "com.apple.Passwords"), app("Keychain Access", "com.apple.keychainaccess"), app("1Password", "com.1password.1password"),
    app("1Password 7", "com.agilebits.onepassword7"), app("Bitwarden", "com.bitwarden.desktop"), app("KeePassXC", "org.keepassxc.keepassxc"),
    app("SecurityAgent", "com.apple.SecurityAgent"), app("Bitwarden", "some.other.id"), app("PASSWORDS", "COM.APPLE.PASSWORDS"), app("HDFC Bank", "com.example.phoneapp"),
    web("https://netbanking.hdfcbank.com/netbanking/"), web("https://www.icicibank.com"), web("https://sbi.bank.in/"), web("https://retail.onlinesbi.sbi/retail/login.htm"),
    web("https://www.bankofamerica.com"), web("https://secure.chase.com/web/auth"), web("https://my-bank.example"), web("https://www.hsbc.co.uk"), web("https://www.hsbc.co.in"),
    web("https://kite.zerodha.com/dashboard"), web("https://groww.in"), web("https://www.paypal.com/in/home"), web("https://pay.google.com"), web("https://online.citi.com"),
    web("https://www.sbicard.com"), web("https://www.nwolb.com"), web("https://myaccount.google.com/payments-and-subscriptions"), web("https://bank.barclays.co.uk"), web("https://monzo.com"), web("https://CHASE.com"), web("https://chase.com./login"), web("http://www.chase.com:8443/"),
    web("https://my.1password.com/vaults"), web("chrome://password-manager/passwords"), web("about:logins"), web("chrome://settings/payments"),
])
func keepsPrivate(window: FrontWindow) { #expect(SafetyCheck().mayRead(window).kind == .block) }

@Test(arguments: [
    page, slack, mail, finder, terminal, settings, notes, web("https://www.google.com/search?q=hdfc+bank"), web("https://en.wikipedia.org/wiki/Bank"),
    web("https://example.com/chase.com/login"), web("https://notchase.com"), web("https://chase.com.example.org"), web("https://www.burbankca.gov"), web("https://purchase.example"),
    web("https://discover.example.com"), web("https://myaccount.google.com/security"), web("https://gemini.google.com"), web("chrome://newtab/"), web("chrome://settings/appearance"), app("Password notes", "com.example.notes"),
    app("Google Chrome", "com.google.Chrome"), app("", ""),
])
func readsTheRest(window: FrontWindow) { #expect(SafetyCheck().mayRead(window) == .allow) }

@Test(arguments: ["example.com", "Example.com", " example.com ", "www.example.com", "https://www.example.com/private", "*.example.com", ".example.com", "example.com:8080", "example"])
func addedSitesCoverSubdomains(site: String) {
    let check = SafetyCheck(privateSites: [site])
    for address in ["https://example.com", "https://www.example.com/a", "https://deep.docs.example.com/x?y=1", "http://EXAMPLE.com:8080"] {
        #expect(check.mayRead(web(address)).kind == .block)
    }
    for address in ["https://notexample.com", "https://examples.org", "https://other.net/example.com"] { #expect(check.mayRead(web(address)) == .allow) }
}

@Test func addedSiteMayBeAName() { #expect(SafetyCheck(privateSites: ["Acme Payroll"]).mayRead(web("https://acmepayroll.example")).kind == .block) }

@Test(arguments: ["com.example.Diary", "COM.EXAMPLE.DIARY", "My Diary", "my diary", " My Diary ", "My Diary.app", "Diary"])
func addedAppsMatchByIDOrName(entry: String) {
    let check = SafetyCheck(privateApps: [entry])
    #expect(check.mayRead(app("My Diary", "com.example.Diary")).kind == .block)
    #expect(check.mayRead(app("Diaryland", "com.example.DiaryLand")) == .allow)
}

@Test func emptyEntriesHideNothing() {
    let check = SafetyCheck(privateApps: ["", "  ", ".app"], privateSites: ["", " ", "https://", "/", "."])
    for window in [page, slack, app("", "")] { #expect(check.mayRead(window) == .allow) }
}

/// The reason is also used inside a longer sentence, so it is one phrase without a full stop.
@Test func saysWhatIsPrivate() {
    #expect(SafetyCheck().mayRead(app("1Password", "com.1password.1password")) == .block("1Password is private"))
    #expect(SafetyCheck().mayRead(web("https://www.chase.com")) == .block("chase.com is private"))
}

@Test func onlyLeavesAPrivateWindow() {
    let vault = screen(app("1Password", "com.1password.1password"), item(.button, "Copy"), item(.textField, "Search", at: true))
    for action in [click(), type("a"), type("a", into: 2), press("cmd+t"), press("tab"), .scroll(.down, .page), .copyText(from: [ElementID(1)])] {
        #expect(review(action, on: vault).kind == .block)
        // The window alone is enough, and so is a screen that was read before the window came to the front.
        #expect(SafetyCheck().review(action, window: vault.window, screen: nil).kind == .block)
        #expect(SafetyCheck().review(action, window: vault.window, screen: screen(page, item(.button, "Next"), item(.textField, "Name"))).kind == .block)
        #expect(SafetyCheck().review(action, window: nil, screen: vault).kind == .block)
        #expect(SafetyCheck().review(action, window: page, screen: vault).kind == .block)
    }
    #expect(review(.openApp("Safari"), on: vault) == .allow)
    #expect(review(.openURL(URL(string: "https://example.com")!), on: vault) == .allow)
    #expect(review(.openURL(URL(string: "file:///etc/passwd")!), on: vault).kind == .block)
}

@Test func addedPlacesAreGuardedToo() {
    let check = SafetyCheck(privateApps: ["Notes"], privateSites: ["example.com"])
    #expect(review(.scroll(.down, .page), on: screen(notes), check).kind == .block)
    #expect(review(.scroll(.down, .page), on: screen(page), check).kind == .block)
    #expect(review(.scroll(.down, .page), on: screen(slack), check) == .allow)
}

@Test func everyPageInTheWindowCounts() {
    let news = URL(string: "https://example.com")!, bank = URL(string: "https://bank.example")!
    let safety = SafetyCheck()
    #expect(safety.mayRead(FrontWindow(app: page.app, url: news, otherPages: [news])) == .allow)
    #expect(safety.mayRead(FrontWindow(app: page.app, url: news, otherPages: [bank])).kind == .block)
    #expect(safety.mayRead(FrontWindow(app: page.app, url: URL(string: "blob:https://bank.example/1234")!)).kind == .block)
    #expect(safety.mayRead(FrontWindow(app: page.app, url: URL(string: "view-source:https://bank.example/")!)).kind == .block)
}
