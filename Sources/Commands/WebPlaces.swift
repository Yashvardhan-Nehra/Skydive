import Core
import Foundation

enum WebPlaces {
    /// Sites people name without an address, written without spaces because "you tube" and "YouTube" sound the same.
    /// Left out: names that are also apps or differ by country, such as Slack and Amazon.
    private static let sites = [
        "google": "www.google.com", "gmail": "mail.google.com", "googlemaps": "www.google.com/maps", "googledrive": "drive.google.com",
        "googledocs": "docs.google.com", "googlesheets": "sheets.google.com", "googleslides": "slides.google.com",
        "googlecalendar": "calendar.google.com", "googlemeet": "meet.google.com", "googlenews": "news.google.com",
        "googletranslate": "translate.google.com", "youtube": "www.youtube.com", "instagram": "www.instagram.com",
        "facebook": "www.facebook.com", "linkedin": "www.linkedin.com", "twitter": "x.com", "reddit": "www.reddit.com",
        "pinterest": "www.pinterest.com", "quora": "www.quora.com", "wikipedia": "www.wikipedia.org", "github": "github.com",
        "stackoverflow": "stackoverflow.com", "hackernews": "news.ycombinator.com", "chatgpt": "chatgpt.com",
        "netflix": "www.netflix.com", "yahoo": "www.yahoo.com", "bing": "www.bing.com", "duckduckgo": "duckduckgo.com",
    ]

    /// "report.pdf" has a dot too, so a bare name must end in one of these to count as an address.
    private static let endings: Set = [
        "com", "org", "net", "edu", "gov", "info", "biz", "io", "ai", "app", "dev", "me", "tv", "co", "in", "uk", "us", "eu",
        "ca", "au", "nz", "ie", "sg", "ae", "de", "fr", "nl", "es", "ch", "jp", "xyz", "online", "store", "shop", "blog", "tech",
    ]

    static func named(_ words: [Word]) -> URL? {
        sites[words.map(\.plain).joined()].flatMap { try? ActionCodec.webAddress($0) }
    }

    static func search(_ place: String, for query: String) -> URL? {
        switch place {
        case "google", "web", "internet", "online": URL(string: "https://www.google.com/search")?.appending(queryItems: [URLQueryItem(name: "q", value: query)])
        case "youtube", "you tube": URL(string: "https://www.youtube.com/results")?.appending(queryItems: [URLQueryItem(name: "search_query", value: query)])
        default: nil
        }
    }

    /// Reads "instagram.com" and, as dictated, "docs dot google dot com slash forms".
    static func address(_ words: [Word]) -> URL? {
        var text = words.plain
        for (spoken, written) in [(" dot ", "."), (" .", "."), (" slash ", "/"), (" dash ", "-"), (" hyphen ", "-")] {
            text = text.replacingOccurrences(of: spoken, with: written)
        }
        guard !text.contains(where: { $0.isWhitespace || $0 == "@" }) else { return nil }
        let hasScheme = text.hasPrefix("http://") || text.hasPrefix("https://")
        let host = (hasScheme ? text.drop { $0 != "/" }.dropFirst(2) : text[...]).prefix { $0 != "/" }
        let names = host.split(separator: ".", omittingEmptySubsequences: false)
        guard names.count > 1, names.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }),
              hasScheme || host.count < text.count || endings.contains(String(names.last!))
        else { return nil }
        return try? ActionCodec.webAddress(text)
    }
}
