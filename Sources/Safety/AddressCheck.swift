import Foundation

/// A page could trick a model into sending screen text out inside a web address, whether it opens the address or types it.
enum AddressCheck {
    /// More characters than this need a question first.
    static let limit = 200

    /// Why this address needs a question, or nil for an ordinary one.
    static func concern(about address: some StringProtocol) -> String? {
        let start = scheme(of: address).map { address.index($0.endIndex, offsetBy: 3) } ?? address.startIndex
        let host = address[start...].prefix { !"/?#".contains($0) }
        let rest = address[host.endIndex...]
        // Without a scheme or a path, "sam@example.com" is an email address.
        if host.contains("@"), start != address.startIndex || rest.hasPrefix("/") {
            return "It carries a user name, which can hide where an address really goes."
        }
        let path = rest.prefix { !"?#".contains($0) }
        let query = rest.prefix { $0 != "#" }.dropFirst(path.count + 1)
        let fragment = rest.drop { $0 != "#" }.dropFirst()
        guard [host, path, query, fragment].contains(where: { isLong(String($0).removingPercentEncoding ?? String($0)) }) else { return nil }
        return "It carries a lot of text, which is one way to send out what is on your screen."
    }

    static func isLong(_ text: String) -> Bool { text.unicodeScalars.count > limit }

    /// The first address inside the text that needs a question, with the reason.
    static func concern(inside text: String) -> String? {
        for word in text.split(whereSeparator: \.isWhitespace) {
            let address = word.drop { "\"“‘'(<[".contains($0) }
            guard isWebAddress(address) else { continue }
            // An address bar takes spaces too, so what follows "?" or "#" may run to the end of the text. "Is it on example.com?" is just a question.
            let hasQuery = address.contains { "?#".contains($0) } && (address.last != "?" || address.contains("/"))
            let whole = hasQuery ? text[address.startIndex...] : address
            if let concern = concern(about: whole) { return concern }
        }
        return nil
    }

    /// True for "javascript:…", "file:///…" and the like, which an address bar would open or even run.
    static func opensSomethingElse(_ text: String) -> Bool {
        // Browsers skip line breaks and hidden characters, even inside "javascript:".
        var visible = String.UnicodeScalarView()
        visible.append(contentsOf: text.unicodeScalars.lazy.filter { ![.control, .format].contains($0.properties.generalCategory) })
        let address = String(visible).trimmingCharacters(in: .whitespaces).lowercased()

        if let scheme = scheme(of: address) { return !["http", "https"].contains(String(scheme)) }
        if address.hasPrefix("javascript:") || address.hasPrefix("vbscript:") { return true }
        // "Data: a history" is a search.
        return ["data", "file", "blob", "view-source", "about", "mailto", "tel", "sms", "facetime"].contains { scheme in
            address.hasPrefix(scheme + ":") && address.dropFirst(scheme.count + 1).first?.isWhitespace == false
        }
    }

    /// What comes before "://" at the start of an address.
    private static func scheme<Text: StringProtocol>(of address: Text) -> Text.SubSequence? {
        guard let mark = address.range(of: "://") else { return nil }
        let scheme = address[..<mark.lowerBound]
        return !scheme.isEmpty && scheme.allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) } ? scheme : nil
    }

    private static func isWebAddress(_ word: Substring) -> Bool {
        if let scheme = scheme(of: word) { return ["http", "https"].contains(scheme.lowercased()) }
        let host = word.prefix { !"/?#".contains($0) }
        let isHost = host.hasPrefix("localhost") || host.contains(".") && !host.hasPrefix(".")
        return isHost && host.allSatisfy { $0.isLetter || $0.isNumber || "-._:@%".contains($0) }
    }
}

/// Whether the text holds a payment card number: 13 to 19 digits that pass the Luhn check, however they are spaced.
func holdsCardNumber(_ text: String) -> Bool {
    // Each run is a list of digit groups with only spaces and dashes between them.
    var run: [[Int]] = [[]]
    for scalar in text.unicodeScalars where scalar.properties.generalCategory != .format {
        if scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue {
            run[run.count - 1].append(Int(digit))
        } else if scalar.properties.isWhitespace || scalar.properties.isDash {
            if !run[run.count - 1].isEmpty { run.append([]) }
        } else {
            if hasCard(in: run) { return true }
            run = [[]]
        }
    }
    return hasCard(in: run)
}

/// A card number starts and ends with whole groups, so other numbers beside it don't hide it.
private func hasCard(in groups: [[Int]]) -> Bool {
    groups.indices.contains { start in
        var digits: [Int] = []
        for group in groups[start...] {
            digits += group
            if digits.count > 19 { return false }
            if digits.count >= 13, digits[0] != 0, passesLuhn(digits) { return true }
        }
        return false
    }
}

private func passesLuhn(_ digits: [Int]) -> Bool {
    let sum = digits.reversed().enumerated().reduce(0) { sum, item in
        let doubled = item.offset % 2 == 1 ? item.element * 2 : item.element
        return sum + (doubled > 9 ? doubled - 9 : doubled)
    }
    return sum % 10 == 0
}
