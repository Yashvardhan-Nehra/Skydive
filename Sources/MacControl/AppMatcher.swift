import Foundation

struct AppChoice: Sendable {
    /// The names it goes by, such as the one on disk and the one in the person's language.
    var names: [String]
    var url: URL
    var isRunning = false
}

/// Finds the app a person means by "chrome", "vs code" or "the calculator".
enum AppMatcher {
    static func best(for spoken: String, in apps: [AppChoice]) -> AppChoice? {
        var words = words(in: spoken)
        if words.count > 1, ["the", "my"].contains(words[0]) { words.removeFirst() }
        if words.count > 1, ["app", "application"].contains(words[words.count - 1]) { words.removeLast() }
        let wanted = words.joined()
        guard !wanted.isEmpty else { return nil }
        return apps
            .compactMap { app in app.names.compactMap { score(wanted, for: $0) }.max { $0 < $1 }.map { (app, $0) } }
            .max { ($0.1.kind, $0.0.isRunning ? 1 : 0, $0.1.share) < ($1.1.kind, $1.0.isRunning ? 1 : 0, $1.1.share) }?.0
    }

    /// 3 for the whole name, 2 for whole words of it, 1 for the beginnings of its words.
    private typealias Score = (kind: Int, share: Double)

    private static func score(_ wanted: String, for name: String) -> Score? {
        let words = words(in: name)
        let share = Double(wanted.count) / Double(max(1, words.joined().count))
        if share == 1, words.joined() == wanted { return (3, 1) }
        if canSpell(wanted[...], with: words[...], wholeWords: true) { return (2, share) }
        // One letter alone, as in "open X", is more likely to be something else.
        if wanted.count > 1, canSpell(wanted[...], with: words[...], wholeWords: false) { return (1, share) }
        return nil
    }

    /// True if `text` is made of words of the name in their order, or of the beginnings of those words. Words may be left out.
    private static func canSpell(_ text: Substring, with words: ArraySlice<String>, wholeWords: Bool) -> Bool {
        guard !text.isEmpty else { return true }
        guard let word = words.first else { return false }
        let common = zip(text, word).prefix { $0 == $1 }.count
        let lengths = wholeWords ? (common == word.count ? [common] : []) : Array(stride(from: common, to: 0, by: -1))
        return lengths.contains { canSpell(text.dropFirst($0), with: words.dropFirst(), wholeWords: wholeWords) }
            || canSpell(text, with: words.dropFirst(), wholeWords: wholeWords)
    }

    private static func words(in name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The apps in these folders and in the folders right inside them.
    static func apps(in folders: [URL]) -> [AppChoice] {
        func contents(of folder: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        }
        let all = folders.flatMap(contents)
        let nested = all.filter { $0.pathExtension != "app" && $0.hasDirectoryPath }.flatMap(contents)
        return (all + nested).filter { $0.pathExtension == "app" }.map { url in
            let shown = FileManager.default.displayName(atPath: url.path)
            return AppChoice(names: [url.deletingPathExtension().lastPathComponent, shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown], url: url)
        }
    }
}
