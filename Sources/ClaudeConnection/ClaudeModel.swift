import Core
import Foundation

/// Asks Claude for the next action. Each step is a request of its own, so no earlier screen is sent again.
public struct ClaudeModel: ActionModel {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let modelID: String
    private let credential: @Sendable () async throws -> ClaudeCredential
    private let send: Send
    private let wait: @Sendable (Duration) async throws -> Void

    public init(modelID: String, credential: @escaping @Sendable () async throws -> ClaudeCredential) {
        self.init(modelID: modelID, credential: credential, send: Self.overInternet, wait: { try await Task.sleep(for: $0) })
    }

    init(modelID: String, credential: @escaping @Sendable () async throws -> ClaudeCredential,
         send: @escaping Send, wait: @escaping @Sendable (Duration) async throws -> Void) {
        self.modelID = modelID
        self.credential = credential
        self.send = send
        self.wait = wait
    }

    public var sendsDataOffMac: Bool { true }

    public var name: String { Self.name(of: modelID) }

    /// "claude-opus-5-6" becomes "Claude Opus 5.6".
    static func name(of modelID: String) -> String {
        let parts = modelID.split(separator: "-")
        let words = parts.filter { Int($0) == nil }.map(\.capitalized)
        // Eight digits are a release date.
        let version = parts.filter { Int($0) != nil && $0.count < 8 }.joined(separator: ".")
        return (words + [version]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    public func nextAction(for request: ModelRequest) async throws -> ModelReply {
        let message = ModelPrompt.message(for: request, characterLimit: 16_000)
        let (data, timesSent) = try await ask(message)
        let reply = try ClaudeReply(data)
        let usage = ModelUsage(inputTokens: reply.usage?.input_tokens ?? 0, outputTokens: reply.usage?.output_tokens ?? 0,
                               charactersSentOffMac: message.count * timesSent)
        return try ModelReply(reply.answer(), to: request, usage: usage)
    }

    /// Opens the connection, so the first step does not have to wait for that. Carries no key and no text.
    public func warmUp() async {
        var request = URLRequest(url: Self.server, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        _ = try? await send(request)
    }

    /// Sends the message, and up to twice more if Claude is busy. Also returns how many times it left this Mac.
    private func ask(_ message: String) async throws -> (reply: Data, timesSent: Int) {
        let credential = try await credential()
        let request = try httpRequest(message, credential)
        var timesSent = 0
        while true {
            try Task.checkCancellation()
            timesSent += 1
            let mayRetry = timesSent <= 2
            let data: Data, response: HTTPURLResponse
            do {
                (data, response) = try await send(request)
            } catch where Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            } catch URLError.networkConnectionLost where mayRetry {
                // The connection kept from the last step may have closed since.
                continue
            } catch {
                throw ModelError(noReply: error)
            }
            if response.statusCode == 200 { return (data, timesSent) }
            let failure = ClaudeFailure(data, response)
            guard mayRetry, let delay = failure.delay(beforeRetry: timesSent) else {
                throw failure.modelError(model: name, credential: credential)
            }
            try await wait(delay)
        }
    }

    private static let server = URL(string: "https://api.anthropic.com")!

    private func httpRequest(_ message: String, _ credential: ClaudeCredential) throws -> URLRequest {
        var request = URLRequest(url: Self.server.appending(path: "v1/messages"), timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        switch credential {
        case .apiKey(let key): request.setValue(key, forHTTPHeaderField: "x-api-key")
        case .accessToken(let token): request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        }

        // Lets another Claude model answer in the same call if a safety filter stops this one, which Haiku does not support.
        var fallback = ""
        if !modelID.hasPrefix("claude-haiku") {
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            fallback = #","fallbacks":"default""#
        }
        func quoted(_ text: String) throws -> String { String(decoding: try JSONEncoder().encode(text), as: UTF8.self) }
        // Thinking counts towards max_tokens, so the limit is far above what an action needs.
        // The schema goes in exactly as written, because Claude has to compile a changed one again.
        request.httpBody = Data("""
        {"model":\(try quoted(modelID)),"max_tokens":8000,"system":\(try quoted(ModelPrompt.rules)),\
        "messages":[{"role":"user","content":\(try quoted(message))}],\
        "output_config":{"effort":"low","format":{"type":"json_schema","schema":\(ActionCodec.schema)}}\(fallback)}
        """.utf8)
        return request
    }
}

// MARK: The real connection

extension ClaudeModel {
    /// Shared by every request, so each step reuses the connection the last one opened. Keeps nothing on disk.
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    static let overInternet: Send = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    /// Keeps the key and the screen text from following a redirect to another address.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
