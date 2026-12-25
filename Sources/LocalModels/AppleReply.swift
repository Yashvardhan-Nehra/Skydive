import Core
import FoundationModels

private typealias Schema = DynamicGenerationSchema

extension GenerationSchema {
    /// The shapes that fit this request, in the form Apple's model takes.
    static func reply(to request: ModelRequest) throws -> GenerationSchema {
        try GenerationSchema(root: Schema(name: "Reply", anyOf: request.replyShapes.map { schema(for: $0) }), dependencies: [])
    }

    /// "done" comes first, so the model decides that before it picks an action.
    private static func schema(for shape: ReplyShape) -> Schema {
        Schema(name: shape.name, properties: [
            .init(name: "done", schema: constant(shape.action == "finish" ? "yes" : "no")), .init(name: "action", schema: constant(shape.action)),
        ] + shape.fields.map { field in
            // Optional wherever Core has a default. A field the model doesn't expect makes it write blanks without end.
            .init(name: field.name, schema: schema(for: field, in: shape), isOptional: field.isOptional)
        })
    }

    private static func schema(for field: ReplyShape.Field, in shape: ReplyShape) -> Schema {
        switch field.kind {
        case .text: Schema(type: String.self)
        case .flag: Schema(type: Bool.self)
        case .word(let words): Schema(name: field.name.capitalized, anyOf: words)
        case .number(let numbers): choice("\(shape.name)_element", of: numbers)
        case .numbers(let numbers): Schema(arrayOf: choice("\(shape.name)_element", of: numbers), minimumElements: 1)
        }
    }

    private static func constant(_ value: String) -> Schema { Schema(type: String.self, guides: [.constant(value)]) }

    /// A choice between runs such as 3...9.
    private static func choice(_ name: String, of numbers: [Int]) -> Schema {
        var runs: [ClosedRange<Int>] = []
        for number in numbers {
            if let last = runs.last, last.upperBound + 1 == number { runs[runs.count - 1] = last.lowerBound...number } else { runs.append(number...number) }
        }
        let choices = runs.map { Schema(type: Int.self, guides: [.range($0)]) }
        return choices.count == 1 ? choices[0] : Schema(name: name, anyOf: choices)
    }
}
