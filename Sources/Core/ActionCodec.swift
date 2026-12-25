import Foundation

/// The JSON form of an action, the same for every model so they can be compared fairly.
public enum ActionCodec {
    /// JSON Schema for one reply.
    public static let schema = """
    {"type":"object","additionalProperties":false,"required":["note","action"],"properties":{\
    "note":{"type":"string","description":"Why, in at most 12 words"},\
    "action":{"type":"string","enum":["open_app","open_url","click","type","press_keys","scroll","copy_text","ask_user","finish"]},\
    "app":{"type":"string"},\
    "url":{"type":"string"},\
    "element":{"type":"integer"},\
    "elements":{"type":"array","items":{"type":"integer"}},\
    "text":{"type":"string"},\
    "press_return":{"type":"boolean"},\
    "keys":{"type":"string"},\
    "direction":{"type":"string","enum":["up","down","left","right"]},\
    "amount":{"type":"string","enum":["little","page","end"]}}}
    """

    private struct Wire: Decodable {
        var note: String?
        var action: String
        var app, url, text, keys, direction, amount: String?
        var element: Int?
        var elements: [Int]?
        var press_return: Bool?
    }

    /// Reads a reply and checks that every element it names is on `screen`. Throws `ModelError.badReply`.
    public static func decode(_ json: String, screen: ScreenSnapshot?) throws -> (action: Action, note: String) {
        // Some local models wrap the object in a code fence or a sentence.
        guard let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}"), start < end,
              let wire = try? JSONDecoder().decode(Wire.self, from: Data(json[start...end].utf8))
        else { throw ModelError.badReply("Reply with one JSON object that has \"note\" and \"action\".") }

        func need<T>(_ value: T?, _ field: String) throws -> T {
            guard let value else { throw ModelError.badReply("\"\(wire.action)\" needs \"\(field)\".") }
            return value
        }
        func text(_ value: String?, _ field: String) throws -> String {
            let value = try need(value, field)
            guard !value.allSatisfy(\.isWhitespace) else { throw ModelError.badReply("\"\(field)\" is empty.") }
            return value
        }
        func onScreen(_ number: Int) throws -> ElementID {
            let id = ElementID(number)
            guard screen?.element(id) != nil else {
                throw ModelError.badReply("There is no element \(number) on the current screen.")
            }
            return id
        }

        let action: Action
        switch wire.action {
        case "open_app":
            action = .openApp(try text(wire.app ?? wire.text, "app").trimmingCharacters(in: .whitespaces))
        case "open_url":
            action = .openURL(try webAddress(text(wire.url ?? wire.text, "url")))
        case "click":
            action = .click(try onScreen(need(wire.element ?? wire.elements?.first, "element")))
        case "type":
            action = .type(try need(wire.text, "text"), into: try wire.element.map(onScreen), pressReturn: wire.press_return ?? false)
        case "press_keys":
            let keys = try text(wire.keys ?? wire.text, "keys")
            guard let combo = KeyCombo(keys) else { throw ModelError.badReply("\"\(keys)\" is not a key combination such as \"cmd+t\".") }
            action = .press(combo)
        case "scroll":
            action = .scroll(ScrollDirection(rawValue: wire.direction ?? "down") ?? .down, ScrollAmount(rawValue: wire.amount ?? "page") ?? .page)
        case "copy_text":
            let numbers = try need(wire.elements ?? wire.element.map { [$0] }, "elements")
            guard !numbers.isEmpty else { throw ModelError.badReply("\"elements\" is empty.") }
            action = .copyText(from: try numbers.map(onScreen))
        case "ask_user":
            action = .askUser(try text(wire.text, "text"))
        case "finish":
            action = .finish(wire.text ?? "Done")
        default:
            throw ModelError.badReply("\"\(wire.action)\" is not one of the actions.")
        }
        return (action, wire.note ?? "")
    }

    /// Accepts "instagram.com" as well as full addresses. Only web pages, never files or app links.
    public static func webAddress(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), host.contains(".") || host == "localhost"
        else { throw ModelError.badReply("\"\(trimmed.oneLine(limit: 80))\" is not a web address.") }
        return url
    }
}
