import Core

/// One action a local model may choose now, with the fields it needs. A small model leaves fields out unless the format demands them.
struct ReplyShape {
    enum Kind { case text, flag, word([String]), number([Int]), numbers([Int]) }
    struct Field {
        let name: String
        let kind: Kind
        var isOptional = false
    }
    let action: String
    /// Differs from the action where one action has two shapes.
    let name: String
    let fields: [Field]

    init(_ action: String, name: String? = nil, _ fields: [Field]) {
        self.action = action
        self.name = name ?? action
        self.fields = fields
    }
}

extension ModelRequest {
    /// Only actions that can work on this screen, so the model can't choose anything else.
    var replyShapes: [ReplyShape] {
        var shapes = [
            ReplyShape("finish", [.init(name: "text", kind: .text, isOptional: true)]),
            ReplyShape("open_url", [.init(name: "url", kind: .text)]),
            ReplyShape("press_keys", [.init(name: "keys", kind: .text)]),
        ]
        if missingApp == nil { shapes.append(ReplyShape("open_app", [.init(name: "app", kind: .text)])) }
        if mayAsk { shapes.append(ReplyShape("ask_user", [.init(name: "text", kind: .text)])) }
        guard let screen = visibleScreen else { return shapes }

        shapes.append(ReplyShape("scroll", [.init(name: "direction", kind: .word(ScrollDirection.allCases.map(\.rawValue))),
                                            .init(name: "amount", kind: .word(ScrollAmount.allCases.map(\.rawValue)), isOptional: true)]))
        func numbers(_ elements: [ScreenElement]) -> [Int] { elements.map(\.id.number).sorted() }
        // Links in a heading are listed on their own. Asked a question, the model would click the answer instead of reading it out.
        let onlyToRead: Set<ElementRole> = isQuestion ? [.heading, .text, .image] : [.heading]
        let clickable = numbers(screen.elements.filter { $0.isUsable && !onlyToRead.contains($0.role) })
        if !clickable.isEmpty { shapes.append(ReplyShape("click", [.init(name: "element", kind: .number(clickable))])) }
        if !screen.elements.isEmpty { shapes.append(ReplyShape("copy_text", [.init(name: "elements", kind: .numbers(numbers(screen.elements)))])) }

        // Right after typing, the model likes to type there again, which only adds more of the same.
        let hasTyped = hasJustTyped
        let fields = screen.elements.filter { $0.role == .textField && $0.isUsable && !(hasTyped && $0.isFocused) }
        // Return in a message field sends it, so there it takes a step of its own.
        let searchFields = numbers(fields.filter(\.isSearchField))
        if !searchFields.isEmpty {
            shapes.append(ReplyShape("type", name: "search", [.init(name: "text", kind: .text), .init(name: "element", kind: .number(searchFields)),
                                                              .init(name: "press_return", kind: .flag, isOptional: true)]))
        }
        let otherFields = numbers(fields.filter { !$0.isSearchField })
        let hasCursor = !hasTyped && screen.elements.contains { $0.isFocused && $0.role != .passwordField }
        if !otherFields.isEmpty || hasCursor {
            shapes.append(ReplyShape("type", [.init(name: "text", kind: .text)]
                + (otherFields.isEmpty ? [] : [.init(name: "element", kind: .number(otherFields), isOptional: hasCursor)])))
        }
        return shapes
    }

    /// The shapes as JSON Schema, for programs that serve a model. Written by hand because models fill in the fields in this order.
    var replySchema: String {
        func quoted(_ words: [String]) -> String { "[" + words.map { "\"\($0)\"" }.joined(separator: ",") + "]" }
        func schema(_ kind: ReplyShape.Kind) -> String {
            switch kind {
            case .text: #"{"type":"string","minLength":1}"#
            case .flag: #"{"type":"boolean"}"#
            case .word(let words): #"{"type":"string","enum":\#(quoted(words))}"#
            case .number(let numbers): #"{"type":"integer","enum":\#(numbers)}"#
            case .numbers(let numbers): #"{"type":"array","minItems":1,"maxItems":20,"items":{"type":"integer","enum":\#(numbers)}}"#
            }
        }
        let shapes = replyShapes.map { shape in
            let fields = [#""note":{"type":"string","maxLength":80}"#, #""action":{"type":"string","enum":["\#(shape.action)"]}"#]
                + shape.fields.map { #""\#($0.name)":\#(schema($0.kind))"# }
            // An answer without words helps nobody.
            let required = ["note", "action"] + shape.fields.filter { !$0.isOptional || $0.name == "text" }.map(\.name)
            return #"{"type":"object","additionalProperties":false,"required":\#(quoted(required)),"properties":{\#(fields.joined(separator: ","))}}"#
        }
        return #"{"anyOf":[\#(shapes.joined(separator: ","))]}"#
    }

    /// The action to take, once it has passed the checks that small models need. Throws `ModelError.badReply`.
    func checked(_ action: Action) throws -> Action {
        // Small models tend to ask for the email address or the password, which are not for them to know.
        if case .askUser = action, visibleScreen?.asksToSignIn == true { return .askUser("Please fill in this sign-in page yourself, then answer “done”.") }
        if let objection = objection(to: action) { throw ModelError.badReply(objection) }
        return action
    }
}

extension ScreenElement {
    fileprivate var isSearchField: Bool { role == .textField && label.localizedCaseInsensitiveContains("search") }
}
