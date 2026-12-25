import Foundation

/// Words the person is likely to say: commands, well-known sites and the apps on this Mac.
///
/// `SpeechTranscriber` ignores the contextual strings that Apple's API offers, so these pick between the
/// readings it gives for the same sound. That turns "Open cloud" into "Open Claude".
struct Hints: Sendable {
    struct Reading: Equatable, Sendable {
        var text: String
        /// From 0 to 1.
        var confidence: Double
    }

    /// On test recordings, bigger values fixed hardly more commands and began to spoil ordinary sentences.
    private static let margin = 0.2

    private static let commandWords = """
    scroll down up left right top bottom page back forward next previous new tab window close open quit click press \
    enter return escape delete space type copy paste cut undo redo save select stop switch go zoom search find refresh \
    reload show hide submit accept decline reject cancel play pause mute volume google chrome youtube instagram whatsapp github gmail linkedin \
    figma google.com youtube.com instagram.com github.com linkedin.com
    """

    private let words: Set<String>

    init(appNames: [String]) {
        words = Set(([Self.commandWords] + appNames).flatMap(Self.words))
    }

    /// The first reading, unless one that is almost as likely has more of the known words. `readings` start with the likeliest.
    func best(of readings: [Reading]) -> String {
        guard let first = readings.first else { return "" }
        let likely = readings.filter { $0.confidence >= first.confidence - Self.margin }
        return likely.reduce(first) { knownWords(in: $1.text) > knownWords(in: $0.text) ? $1 : $0 }.text
    }

    private func knownWords(in text: String) -> Int {
        Self.words(in: text).count(where: words.contains)
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "'" }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".'")) }
    }

    static func installedAppNames() -> [String] {
        let files = FileManager.default
        let folders = files.urls(for: .applicationDirectory, in: [.localDomainMask, .systemDomainMask, .userDomainMask])
        return folders.flatMap { folder -> [String] in
            let found = files.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .skipsHiddenFiles])
            return found?.compactMap { item in
                guard let app = item as? URL, app.pathExtension == "app" else { return nil }
                return files.displayName(atPath: app.path).replacing(".app", with: "")
            } ?? []
        }
    }
}
