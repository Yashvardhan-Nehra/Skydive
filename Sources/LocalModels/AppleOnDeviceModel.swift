import Core
import Foundation
import FoundationModels

/// Apple's own model, which comes with macOS and runs on this Mac.
public struct AppleOnDeviceModel: ActionModel {
    public let name = "Apple's on-device model"
    public let sendsDataOffMac = false

    public init() {}

    /// What to do before this model can be used. Nil when it is ready.
    public static var problem: String? {
        guard #available(macOS 27, *) else { return "Apple's on-device model needs macOS 27. Update macOS, or choose another model in Settings." }
        return problem(for: SystemLanguageModel.default.availability)
    }

    static func problem(for availability: SystemLanguageModel.Availability) -> String? {
        switch availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This Mac can't run Apple's on-device model. Choose another model in Settings."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings to use Apple's on-device model."
        case .unavailable(.modelNotReady): "macOS is still getting its on-device model ready. Try again in a few minutes."
        case .unavailable: unavailable
        }
    }

    private static let unavailable = "Apple's on-device model can't be used right now. Try again later, or choose another model in Settings."

    /// Loads the model, so the first request doesn't wait for it.
    public func warmUp() async {
        guard Self.problem == nil else { return }
        // Warming the session that later answers makes that answer slower.
        LanguageModelSession().prewarm()
    }

    public func nextAction(for request: ModelRequest) async throws -> ModelReply {
        guard #available(macOS 27, *), Self.problem == nil else { throw ModelError.notReady(Self.problem ?? Self.unavailable) }
        do {
            let model = SystemLanguageModel.default
            let instructions = Instructions(ApplePrompt.instructions)
            let room = try await model.contextSize - Self.replyLimit - model.tokenCount(for: instructions) - Self.overhead
            let prompt = try await ApplePrompt.message(for: request, room: room) { try await model.tokenCount(for: $0) }
            let response = try await LanguageModelSession(model: model, instructions: instructions).respond(
                to: prompt, schema: .reply(to: request), includeSchemaInPrompt: false,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: Self.replyLimit))
            let usage = ModelUsage(inputTokens: response.usage.input.totalTokenCount, outputTokens: response.usage.output.totalTokenCount)
            // A reply that hits the limit is closed early, with half a text in it.
            guard usage.outputTokens < Self.replyLimit else { throw ModelError.badReply("The reply was too long. Keep it short.") }
            let (action, note) = try ActionCodec.decode(response.content.jsonString, screen: request.visibleScreen)
            return ModelReply(action: try request.checked(action), note: note, usage: usage)
        } catch {
            throw Self.explain(error)
        }
    }

    /// In tokens, about four characters each.
    private static let replyLimit = 400
    /// What the model adds around each part of the conversation, in tokens.
    private static let overhead = 50

    @available(macOS 27, *)
    static func explain(_ error: any Error) -> any Error {
        switch error {
        case is SystemLanguageModel.Error: return ModelError.notReady(problem ?? unavailable)
        case is GeneratedContent.ParsingError: return ModelError.badReply("Reply with one JSON object.")
        case let error as LanguageModelError:
            switch error {
            case .guardrailViolation, .refusal: return ModelError.refused("Apple's on-device model won't work with the words in this request or on this screen. Choose another model in Settings.")
            case .contextSizeExceeded: return ModelError.failed(ApplePrompt.tooLong)
            case .rateLimited: return ModelError.failed("macOS is limiting its on-device model right now. Try again in a minute.")
            case .unsupportedLanguageOrLocale: return ModelError.failed("Apple's on-device model doesn't know this language. Try English, or choose another model in Settings.")
            case .timeout: return ModelError.failed("Apple's on-device model took too long. Try again.")
            default: return ModelError.failed("Apple's on-device model could not answer. Try again, or choose another model in Settings.")
            }
        // Core's own errors and CancellationError.
        default: return error
        }
    }
}
