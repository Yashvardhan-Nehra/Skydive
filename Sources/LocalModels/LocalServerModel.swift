import Core
import Foundation

/// A model served by another program on this Mac, such as llama.cpp, LM Studio or Ollama.
public struct LocalServerModel: ActionModel {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public var name: String { "\(model) on this Mac" }
    public let sendsDataOffMac = false

    private let endpoint: URL
    private let model: String
    private let key: String?
    private let send: Send

    /// These programs keep only 4,096 tokens unless told otherwise. This many characters of screen leaves room for the rest.
    private static let characterLimit = 6_500

    /// Accepts only an address on this Mac, with or without a path such as /v1.
    public init(address: URL, model: String) throws {
        try self.init(address: address, model: model, send: Self.sendDirectly)
    }

    init(address: URL, model: String, key: String? = nil, send: @escaping Send = Self.sendDirectly) throws {
        var endpoint = URLComponents()
        endpoint.scheme = "http"
        // A name is looked up, and the answer could be another computer. A number can't be.
        switch address.host()?.lowercased() {
        case "localhost", "127.0.0.1": endpoint.host = "127.0.0.1"
        case "::1": endpoint.host = "[::1]"
        default: throw Self.notThisMac
        }
        endpoint.port = address.port
        endpoint.path = "/v1/chat/completions"
        guard address.scheme?.lowercased() == "http", let url = endpoint.url else { throw Self.notThisMac }

        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw ModelError.notReady("Enter the name of the model that the program serves.") }
        // Ollama passes models with such names on to its own servers.
        guard !model.lowercased().hasSuffix("cloud") else {
            throw ModelError.notReady("“\(model)” runs on the internet, not on this Mac. Choose a model that you have downloaded.")
        }
        self.endpoint = url
        self.model = model
        self.key = key
        self.send = send
    }

    /// llama.cpp answers this once the model is in memory.
    func isLoaded() async -> Bool {
        var health = URLRequest(url: endpoint.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "health"), timeoutInterval: 2)
        health.httpMethod = "GET"
        return ((try? await send(health))?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    /// Lets the server read the rules ahead of time. It remembers them, so the first request is answered sooner.
    func readRules() async {
        guard let http = try? post(["messages": [["role": "system", "content": ModelPrompt.rules], ["role": "user", "content": "Request:"]], "max_tokens": 1]) else { return }
        _ = try? await send(http)
    }

    private static let notThisMac = ModelError.notReady("Use an address on this Mac, such as http://127.0.0.1:8080.")

    public func nextAction(for request: ModelRequest) async throws -> ModelReply {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await send(httpRequest(for: request))
        } catch {
            throw problem(with: error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ModelError.failed(Self.explain(status, data)) }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let text = answer.choices.first?.message.content else {
            throw ModelError.failed("The program at \(place) doesn't answer like a model server. Check the address in Settings.")
        }
        let (action, note) = try ActionCodec.decode(text, screen: request.visibleScreen)
        return ModelReply(action: try request.checked(action), note: note, usage: ModelUsage(inputTokens: answer.usage?.prompt_tokens ?? 0,
                                                                        outputTokens: answer.usage?.completion_tokens ?? 0))
    }

    private var place: String { "\(endpoint.host() ?? ""):\(endpoint.port ?? 80)" }

    private func httpRequest(for request: ModelRequest) throws -> URLRequest {
        // JSONSerialization would shuffle the fields of the schema, so it is added as it is.
        let format = #"{"type":"json_schema","json_schema":{"name":"action","strict":true,"schema":\#(request.replySchema)}}"#
        return try post([
            "messages": [
                ["role": "system", "content": ModelPrompt.rules],
                ["role": "user", "content": ModelPrompt.message(for: request, characterLimit: Self.characterLimit) + "\n\n" + request.reminder],
            ],
            "temperature": 0,
            "max_tokens": 500,
        ], adding: #""response_format":\#(format)"#)
    }

    private func post(_ body: [String: Any], adding extra: String? = nil) throws -> URLRequest {
        let body = try JSONSerialization.data(withJSONObject: body.merging(["model": model, "stream": false]) { mine, _ in mine })
        var http = URLRequest(url: endpoint)
        http.httpMethod = "POST"
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { http.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        http.httpBody = extra.map { body.dropLast() + Data(",\($0)}".utf8) } ?? body
        return http
    }

    private struct Answer: Decodable {
        struct Choice: Decodable { var message: Message }
        struct Message: Decodable { var content: String? }
        struct Usage: Decodable { var prompt_tokens, completion_tokens: Int? }
        var choices: [Choice]
        var usage: Usage?
    }

    private func problem(with error: any Error) -> any Error {
        switch (error as? URLError)?.code {
        case .cancelled: CancellationError()
        case .timedOut: ModelError.unreachable("The model at \(place) took too long. Try again, or serve a smaller model.")
        case .some: ModelError.unreachable("Nothing answers at \(place). Start the program that serves the model, then try again.")
        case nil: error
        }
    }

    /// Servers say what went wrong as {"error": {"message": "…"}} or {"error": "…"}.
    private static func explain(_ status: Int, _ data: Data) -> String {
        if (300..<400).contains(status) { return "The model server tried to pass the request on to another address, so it was stopped." }
        let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"]
        let reason = (error as? [String: Any])?["message"] as? String ?? error as? String ?? "error \(status)"
        return "The model server could not answer: \(reason.oneLine(limit: 200))"
    }
}

// MARK: Staying on this Mac

extension LocalServerModel {
    /// Uses no proxy, follows no redirect and keeps nothing on disk.
    static func sendDirectly(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: RefuseRedirects())
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
