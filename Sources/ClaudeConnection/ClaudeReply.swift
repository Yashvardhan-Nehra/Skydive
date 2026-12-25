import Core
import Foundation

/// The parts of a 200 reply that the app uses.
struct ClaudeReply: Decodable {
    struct Block: Decodable {
        var type: String
        var text: String?
    }
    struct Usage: Decodable {
        var input_tokens: Int?
        var output_tokens: Int?
    }
    var content: [Block]
    var stop_reason: String?
    var usage: Usage?

    init(_ data: Data) throws {
        do {
            self = try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw ModelError.failed("Claude's reply could not be read. Try again.")
        }
    }

    /// The JSON Claude wrote. Throws if it stopped for any reason other than being done.
    func answer() throws -> String {
        switch stop_reason {
        case "end_turn":
            return content.last { $0.type == "text" }?.text ?? ""
        case "refusal":
            throw ModelError.refused("Claude declined this request for safety reasons. Ask in another way, or do this step yourself.")
        case "max_tokens", "model_context_window_exceeded":
            throw ModelError.badReply("It was too long and got cut off. Keep it short.")
        case "schema_enforcement_failed":
            throw ModelError.badReply("It did not match the JSON form. Use only the fields the action needs.")
        default:
            throw ModelError.failed("Claude stopped before it had an answer. Try again.")
        }
    }
}

extension ModelReply {
    /// Reads the JSON that Claude wrote. A reply that can't be used counts towards `usage` as well.
    init(_ json: @autoclosure () throws -> String, to request: ModelRequest, usage: ModelUsage) throws {
        var screen: ScreenSnapshot?
        if case .visible(let snapshot) = request.screen { screen = snapshot }
        do {
            let (action, note) = try ActionCodec.decode(json(), screen: screen)
            self.init(action: action, note: note, usage: usage)
        } catch ModelError.badReply(let problem, _) {
            throw ModelError.badReply(problem, usage: usage)
        }
    }
}

/// Any answer other than 200.
struct ClaudeFailure {
    private let status: Int
    private let code: String?
    private let message: String?
    private let retryAfter: Double?

    init(_ data: Data, _ response: HTTPURLResponse) {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = body?["error"] as? [String: Any]
        status = response.statusCode
        code = (error?["details"] as? [String: Any])?["error_code"] as? String
        message = error?["message"] as? String
        retryAfter = response.value(forHTTPHeaderField: "retry-after").flatMap { Double($0) }
    }

    private var isOverSpendingLimit: Bool { code == "enforced_spend_limit_reached" }

    /// Nil if trying again would not help, or would keep the person waiting too long.
    func delay(beforeRetry retry: Int) -> Duration? {
        guard status == 429 || status == 529, !isOverSpendingLimit else { return nil }
        let seconds = retryAfter ?? 0.5 * Double(retry)
        return seconds <= 10 ? .seconds(max(0, seconds)) : nil
    }

    func modelError(model: String, credential: ClaudeCredential) -> ModelError {
        // The API writes these for people to read, but nothing sent to it may show up here.
        let reason = message.map { ": “\($0.replacingOccurrences(of: credential.secret, with: "…").oneLine(limit: 200))”" } ?? "."
        switch status {
        case 400:
            // Requests differ only in their text, so this is about the account, such as a data retention setting that rules out the model.
            return .notReady("\(model) did not accept the request\(reason) Choose another model in Settings, or ask whoever manages your Claude account.")
        case 401:
            switch credential {
            case .apiKey: return .notReady("Claude did not accept the API key. Enter a new one in Settings.")
            case .accessToken: return .notReady("Your Claude sign-in has ended. Run “ant auth login” in Terminal, or add an API key in Settings.")
            }
        case 402:
            return .notReady("Your Claude account has no credit or another billing problem. Check Billing at platform.claude.com, then try again.")
        case 403:
            return .notReady("Your Claude account is not allowed to do this\(reason) Ask whoever manages it for access.")
        case 404:
            return .notReady("Your Claude account can't use \(model). Choose another model in Settings.")
        case 429 where isOverSpendingLimit:
            return .notReady("Your Claude account has reached its monthly spending limit. Raise it at platform.claude.com, or wait until it resets.")
        case 429:
            return .unreachable("Your Claude account has sent too many requests. Wait a minute, then try again.")
        case 529:
            return .unreachable("Claude is very busy right now. Try again in a minute.")
        case 500...:
            return .unreachable("Claude is having a problem right now. Try again in a minute.")
        default:
            return .failed("Claude answered with an error (\(status)). Try again.")
        }
    }
}

extension ModelError {
    init(noReply error: any Error) {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed:
            self = .unreachable("There is no internet connection. Connect to the internet, then try again.")
        case .timedOut:
            self = .unreachable("Claude took too long to answer. Try again.")
        default:
            self = .unreachable("Claude could not be reached. Check your internet connection, then try again.")
        }
    }
}
