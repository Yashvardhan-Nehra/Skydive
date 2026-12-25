import Core
import Foundation

/// Extra words for Apple's model. It is small, so it gets the exact form of each reply, and the facts that matter once more at the end.
enum ApplePrompt {
    static let instructions = ModelPrompt.rules + "\n\n" + """
    When to use each action, and exactly how to write it:
    - Everything asked for is done, or the screen answers the question: {"done":"yes","action":"finish","text":"<the answer, or what was done>"}
    - The request names an app that is not in front: {"done":"no","action":"open_app","app":"<name>"}
    - The request names a website, such as Google or YouTube, that is not open: {"done":"no","action":"open_url","url":"https://<address>"}
    - The request says to search the web or Google: {"done":"no","action":"open_url","url":"https://www.google.com/search?q=<words>"}
    - The item to press or open is on the screen, whatever its kind: {"done":"no","action":"click","element":<number>}
    - The search field of this app or page can find it: {"done":"no","action":"type","text":"<words>","element":<number>,"press_return":true}
    - Another text field on the screen needs words: {"done":"no","action":"type","text":"<words>","element":<number>}
    - The request says to copy, and the text is on the screen: {"done":"no","action":"copy_text","elements":[<number>]}
    - The page or list should have it, but the screen doesn't show it: {"done":"no","action":"scroll","direction":"down","amount":"page"}
    - Only the person can do it or knows it: {"done":"no","action":"ask_user","text":"<question>"}
    """

    static let tooLong = "This request is too long for Apple's on-device model. Ask for less at once, or choose another model in Settings."

    /// The prompt, with as much of the screen as fits in `room`. `count` gives the size of a text in the same unit.
    static func message(for request: ModelRequest, room: Int, count: (String) async throws -> Int) async throws -> String {
        var limit = Int.max
        while true {
            let message = ModelPrompt.message(for: request, characterLimit: limit) + "\n\n" + request.reminder
            let size = try await count(message)
            if size <= room { return message }
            guard limit > 0 else { throw ModelError.failed(tooLong) }
            // Shrinks the list of elements in proportion, and a little more.
            let shorter = min(limit, message.count) * room / size * 9 / 10
            limit = shorter < 100 ? 0 : shorter
        }
    }
}
