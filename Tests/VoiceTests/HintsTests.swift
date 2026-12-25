import Testing
@testable import Voice

struct HintsTests {
    private let hints = Hints(appNames: ["Claude", "Voice Memos"])

    private func best(_ readings: (String, Double)...) -> String {
        hints.best(of: readings.map { Hints.Reading(text: $0, confidence: $1) })
    }

    @Test func prefersCommandWordsAndAppNames() {
        #expect(best(("Knew tab", 0.8), ("New tab", 0.7)) == "New tab")
        #expect(best(("Open cloud", 0.8), ("Open Claude", 0.65)) == "Open Claude")
        #expect(best(("Open voice memo's.", 0.8), ("Open Voice Memos.", 0.7)) == "Open Voice Memos.")
    }

    @Test func leavesAClearReadingAlone() {
        #expect(best(("Knew tab", 0.9), ("New tab", 0.5)) == "Knew tab")
    }

    @Test func leavesOrdinarySentencesAlone() {
        #expect(best(("What is the weather", 0.8), ("What is the whether", 0.79)) == "What is the weather")
        #expect(best() == "")
    }
}
