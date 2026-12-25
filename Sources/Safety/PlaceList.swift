import Core
import Foundation

/// Apps and websites that need the same care.
struct PlaceList {
    /// Bundle IDs, the first parts of one, or app names.
    var apps: [String] = []
    /// "example.com" covers its subdomains and "example.com/mail" only that part. A name without a dot, such as "hsbc", matches in any country.
    var sites: [String] = []

    func contains(_ window: FrontWindow) -> Bool { contains(window.app) || window.url.map(contains) == true }

    func contains(_ app: AppIdentity) -> Bool {
        let id = app.bundleID.lowercased()
        let name = " \(plainWords(app.name).joined(separator: " ")) "
        return apps.contains { entry in
            let entry = entry.lowercased()
            let words = plainWords(entry).joined(separator: " ")
            return !words.isEmpty && (id == entry || id.hasPrefix(entry + ".") || name.contains(" \(words) "))
        }
    }

    func contains(_ url: URL) -> Bool {
        guard let host = url.plainHost else { return false }
        let names = host.split(separator: ".")
        return sites.contains { site in
            let parts = site.split(separator: "/", maxSplits: 1)
            guard let name = parts.first else { return false }
            let isHere = host == name || host.hasSuffix("." + name) || !name.contains(".") && names.contains(name)
            return isHere && (parts.count == 1 || url.path().lowercased().hasPrefix("/" + parts[1]))
        }
    }
}

extension PlaceList {
    /// What the person typed in settings. "Slack.app" and "https://www.example.com/a" mean "Slack" and "example.com".
    init(addedApps: [String], addedSites: [String]) {
        apps = addedApps.map { app in
            let app = app.trimmingCharacters(in: .whitespacesAndNewlines)
            return app.lowercased().hasSuffix(".app") ? String(app.dropLast(4)) : app
        }
        sites = addedSites.compactMap { site in
            var site = site.lowercased().filter { !$0.isWhitespace }
            if let scheme = site.range(of: "://") { site.removeSubrange(..<scheme.upperBound) }
            site = String(site.prefix { !"/?#:".contains($0) }.drop { "*.".contains($0) })
            return URL(string: "https://" + site)?.siteName
        }
    }

    static let passwords = PlaceList(
        apps: ["com.apple.Passwords", "com.apple.keychainaccess", "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
               "com.1password", "com.agilebits", "com.bitwarden", "com.lastpass", "com.dashlane", "org.keepassxc", "com.keepassium",
               "com.markmcguill.strongbox", "com.hicknhacksoftware.MacPass", "in.sinew", "com.nordpass", "com.callpod", "com.keepersecurity",
               "com.siber", "me.proton.pass", "com.outercorner", "com.authy",
               "1Password", "Bitwarden", "LastPass", "Dashlane", "KeePass", "KeePassXC", "KeePassium", "Strongbox", "MacPass", "Enpass", "NordPass",
               "Keeper Password Manager", "RoboForm", "Proton Pass", "Keychain Access", "Authy"],
        sites: ["1password", "bitwarden", "lastpass", "dashlane", "keepersecurity", "nordpass", "enpass", "roboform", "pass.proton.me",
                "passwords.google.com", "vault.zoho.com", "vault.zoho.in"])

    /// Banks with "bank" in their name are found by that word, so they are not listed.
    static let money = PlaceList(
        apps: ["PayPal", "PhonePe", "Paytm", "Google Pay", "Zerodha", "Groww", "Coinbase", "Robinhood", "Revolut", "Monzo"],
        sites: [
            // India
            "sbi", "onlinesbi", "sbicard", "pnbindia", "netpnb", "kotak", "indusind", "idbi", "iob.in", "iobnet.co.in", "dbs", "hsbc", "sc.com", "citi",
            "americanexpress", "fin.in", "paytm", "phonepe", "razorpay", "billdesk", "ccavenue", "payu", "cashfree", "instamojo", "mobikwik",
            "freecharge", "cred.club", "bhimupi.org.in", "npci.org.in", "easebuzz", "juspay", "zerodha", "groww", "upstox", "angelone",
            "angelbroking", "5paisa", "icicidirect", "hdfcsec", "hdfcsky", "kotaksecurities", "motilaloswal", "sharekhan", "dhan.co", "indmoney",
            "smallcase", "nuvamawealth", "paytmmoney", "sbisecurities", "sbismart", "axisdirect", "fyers", "aliceblueonline", "iifl",
            "iiflsecurities", "camsonline", "kfintech", "mfcentral", "kuvera", "etmoney", "cdslindia", "nsdl", "coindcx", "wazirx", "coinswitch",
            // United States
            "chase.com", "wellsfargo", "capitalone", "pnc.com", "truist", "td.com", "ally.com", "discover.com", "regions.com", "key.com",
            "huntington.com", "53.com", "mtb.com", "bmo", "sofi.com", "chime.com", "marcus.com", "navyfederal", "usaa", "schwab", "fidelity",
            "vanguard", "etrade", "robinhood.com", "merrilledge", "ml.com", "morganstanley", "jpmorgan", "interactivebrokers", "webull", "betterment",
            "wealthfront", "etoro", "coinbase", "kraken.com", "binance", "paypal", "venmo", "cash.app", "squareup", "zellepay", "wise.com",
            "payoneer", "affirm.com", "klarna", "afterpay", "creditkarma",
            // United Kingdom
            "barclays", "barclaycard", "barclaycardus", "halifax.co.uk", "halifax-online.co.uk", "natwest", "nwolb.com", "rbs.co.uk", "rbsdigital", "santander",
            "nationwide.co.uk", "tsb.co.uk", "monzo", "revolut", "firstdirect", "virginmoney", "chase.co.uk", "nsandi.com", "hl.co.uk",
            "ajbell.co.uk", "trading212", "freetrade.io", "ii.co.uk", "nutmeg.com", "vanguardinvestor", "ig.com", "cmcmarkets", "worldpay", "gocardless",
            // Payment pages of larger sites, such as pay.google.com
            "pay", "payments", "wallet.google.com", "myaccount.google.com/payments", "dashboard.stripe.com", "checkout.stripe.com", "buy.stripe.com", "billing.stripe.com",
        ])

    static let mail = PlaceList(
        apps: ["com.apple.mail", "com.microsoft.Outlook", "com.readdle.smartemail-Mac", "com.readdle.SparkDesktop", "it.bloop.airmail2",
               "org.mozilla.thunderbird", "com.mimestream.Mimestream", "io.canarymail.mac", "ch.protonmail.desktop", "com.superhuman.electron",
               "Outlook", "Spark", "Airmail", "Thunderbird", "Mimestream", "Canary Mail", "Proton Mail", "Superhuman", "Gmail", "Zoho Mail"],
        sites: ["mail", "webmail", "gmail", "outlook", "owa", "roundcube", "icloud.com/mail", "fastmail.com", "hey.com", "superhuman.com",
                "missiveapp.com", "frontapp.com"])

    static let chat = PlaceList(
        apps: ["com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2",
               "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop", "com.hnc.Discord", "org.whispersystems.signal-desktop",
               "com.skype.skype", "com.viber.osx", "com.tencent.xinWeChat", "com.facebook.archon", "Mattermost.Desktop", "im.riot.app",
               "Slack", "Zoom", "Microsoft Teams", "WhatsApp", "Telegram", "Discord", "Signal", "Skype", "Viber", "WeChat", "Messenger",
               "Mattermost", "Webex", "Google Chat", "Zoho Cliq", "Lark", "Beeper"],
        sites: ["slack.com", "chat", "messages", "teams", "cliq", "web.whatsapp.com", "web.telegram.org", "discord.com", "messenger.com",
                "web.skype.com", "webex.com", "app.element.io", "mattermost", "app.zoom.us", "app.intercom.com", "facebook.com/messages",
                "instagram.com/direct", "linkedin.com/messaging", "x.com/messages", "x.com/i/chat", "reddit.com/chat",
                "chatgpt.com", "claude.ai", "gemini.google.com"])

    static let terminals = PlaceList(
        apps: ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty",
               "co.zeit.hyper", "com.github.wez.wezterm", "org.tabby", "com.termius", "dev.commandline.waveterm", "com.apple.ScriptEditor2",
               "Terminal", "iTerm", "iTerm2", "Warp", "Ghostty", "Kitty", "Alacritty", "Hyper", "WezTerm", "Tabby", "Termius"])

    static let fileManagers = PlaceList(
        apps: ["com.apple.finder", "com.cocoatech.PathFinder", "com.binarynights", "Finder", "Path Finder", "ForkLift", "Commander One"])

    /// Here the delete key removes whole items when the cursor is not in text.
    static let itemApps = PlaceList(
        apps: ["com.apple.Photos", "com.apple.Notes", "com.apple.iCal", "com.apple.reminders", "com.apple.AddressBook", "com.apple.VoiceMemos", "com.apple.MobileSMS"])

    static let systemSettings = PlaceList(apps: ["com.apple.systempreferences", "com.apple.Settings", "System Settings", "System Preferences"])
}

extension URL {
    /// The host in lowercase without a dot at the end, which browsers ignore.
    var plainHost: String? {
        // Something a site made or its source, such as blob:https://example.com/1234, belongs to that site.
        if let start = ["blob:", "view-source:"].first(where: absoluteString.lowercased().hasPrefix) {
            return URL(string: String(absoluteString.dropFirst(start.count)))?.plainHost
        }
        guard let host = host()?.lowercased() else { return nil }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        return name.isEmpty ? nil : name
    }

    /// The host as people know it, such as "example.com".
    var siteName: String? { plainHost.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } }
}

/// The words without case, accents or punctuation, and with "&" as a word. Hidden characters go first, so they can't split "Send" in two.
func plainWords(_ text: String) -> [String] {
    var visible = String.UnicodeScalarView()
    visible.append(contentsOf: text.unicodeScalars.lazy.filter { $0.properties.generalCategory != .format && !"'’‘".unicodeScalars.contains($0) })
    return String(visible).replacingOccurrences(of: "&", with: " and ").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .split { !$0.isLetter && !$0.isNumber }.map(String.init)
}
