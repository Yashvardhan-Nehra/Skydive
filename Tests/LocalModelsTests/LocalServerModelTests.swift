import Core
import Foundation
@testable import LocalModels
import Synchronization
import Testing

private let page = ScreenSnapshot(
    window: FrontWindow(app: AppIdentity(name: "Browser", bundleID: "example.browser")),
    elements: [
        ScreenElement(id: ElementID(1), role: .button, label: "Submit"),
        ScreenElement(id: ElementID(2), role: .textField, label: "Name"),
    ])
private let request = ModelRequest(goal: "Submit the form", steps: [], screen: .visible(page))
private let address = URL(string: "http://127.0.0.1:8080")!

private func answer(_ status: Int, _ body: String) -> (Data, URLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: address, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

private func chat(_ content: String) throws -> (Data, URLResponse) {
    let body: [String: Any] = ["choices": [["message": ["role": "assistant", "content": content]]], "usage": ["prompt_tokens": 900, "completion_tokens": 20]]
    return answer(200, String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self))
}

/// What the model says when its server answers like this.
private func reply(_ send: @escaping LocalServerModel.Send) async throws -> ModelReply {
    try await LocalServerModel(address: address, model: "small-model", send: send).nextAction(for: request)
}

private actor Sent {
    var requests: [URLRequest] = []
    func add(_ request: URLRequest) { requests.append(request) }
}

@Test(arguments: [
    ("http://127.0.0.1:8080", "http://127.0.0.1:8080/v1/chat/completions"),
    ("http://localhost:1234/v1", "http://127.0.0.1:1234/v1/chat/completions"),
    ("http://LOCALHOST:11434/", "http://127.0.0.1:11434/v1/chat/completions"),
    ("http://[::1]:8080", "http://[::1]:8080/v1/chat/completions"),
])
func talksToThisMac(address: String, expected: String) async throws {
    let sent = Sent()
    let model = try LocalServerModel(address: #require(URL(string: address)), model: "m") { await sent.add($0); return try chat(#"{"note":"","action":"click","element":1}"#) }
    _ = try await model.nextAction(for: request)
    #expect(await sent.requests.map { $0.url?.absoluteString } == [expected])
}

@Test(arguments: [
    "http://192.168.1.5:8080", "http://example.com/v1", "https://api.example.com", "http://0.0.0.0:8080", "http://127.0.0.1.example.com:8080",
    "http://localhost.example.com", "http://localhost@example.com:8080", "http://127.0.0.1:80@example.com", "http://example.com/127.0.0.1",
    "http://[::ffff:8.8.8.8]:8080", "http://[2001:db8::1]:8080", "http://localhost.:8080", "ftp://127.0.0.1", "file:///v1", "localhost:8080",
])
func refusesOtherComputers(address: String) throws {
    let url = try #require(URL(string: address))
    #expect(throws: ModelError.self) { try LocalServerModel(address: url, model: "m") }
}

@Test(arguments: ["", "  ", "big-model:120b-cloud", "big-model:cloud"])
func refusesModelsThatAreNotHere(model: String) {
    #expect(throws: ModelError.self) { try LocalServerModel(address: address, model: model) }
}

@Test func asksForOneActionAsJSON() async throws {
    let sent = Sent()
    let reply = try await reply { await sent.add($0); return try chat(#"{"note":"It is here","action":"click","element":1}"#) }
    #expect(reply == ModelReply(action: .click(ElementID(1)), note: "It is here", usage: ModelUsage(inputTokens: 900, outputTokens: 20)))

    let http = try #require(await sent.requests.first)
    #expect(http.httpMethod == "POST")
    let sentBody = try #require(http.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: sentBody) as? [String: Any])
    #expect(body["model"] as? String == "small-model")
    #expect(body["temperature"] as? Double == 0)
    let messages = try #require(body["messages"] as? [[String: String]])
    #expect(messages.map { $0["role"] } == ["system", "user"])
    #expect(messages[0]["content"] == ModelPrompt.rules)
    #expect(messages[1]["content"]?.contains("Submit the form") == true)
    let format = try #require(body["response_format"] as? [String: Any])
    #expect(format["type"] as? String == "json_schema")
    let schema = try #require((format["json_schema"] as? [String: Any])?["schema"] as? [String: Any])
    let shapes = try #require(schema["anyOf"] as? [[String: Any]])
    func required(_ action: String) -> [String]? {
        shapes.first { (($0["properties"] as? [String: Any])?["action"] as? [String: Any])?["enum"] as? [String] == [action] }?["required"] as? [String]
    }
    // Without this, a small model says "click" and leaves out what to click.
    #expect(required("click") == ["note", "action", "element"] && required("open_app") == ["note", "action", "app"])
    #expect(required("finish") == ["note", "action", "text"] && required("scroll") == ["note", "action", "direction"])
    #expect(messages[1]["content"]?.hasSuffix(request.reminder) == true)
    // Models write the fields in the order in which the schema lists them.
    #expect(request.replySchema.contains(#""properties":{"note":{"type":"string","maxLength":80},"action":{"type":"string","enum":["click"]},"element":{"type":"integer","enum":[1, 2]}}"#))
}

@Test func getsTheSameChecksAsApplesModel() async throws {
    let search = ScreenSnapshot(window: page.window, elements: [ScreenElement(id: ElementID(1), role: .passwordField, label: "Password")])
    let model = try LocalServerModel(address: address, model: "m") { _ in try chat(#"{"note":"","action":"ask_user","text":"What is your password?"}"#) }
    let atSignIn = try await model.nextAction(for: ModelRequest(goal: "Show my orders", steps: [], screen: .visible(search)))
    #expect(atSignIn.action == .askUser("Please fill in this sign-in page yourself, then answer “done”."))
    await #expect { _ = try await reply { _ in try chat(#"{"note":"","action":"finish","text":"Done"}"#) } } throws: { if case ModelError.badReply = $0 { true } else { false } }
}

@Test func passesOnUnusableRepliesForAnotherTry() async {
    for text in ["I would click Submit.", #"{"note":"n","action":"click","element":99}"#] {
        await #expect { _ = try await reply { _ in try chat(text) } } throws: { if case ModelError.badReply = $0 { true } else { false } }
    }
}

@Test func explainsWhatWentWrong() async {
    await #expect { _ = try await reply { _ in throw URLError(.cannotConnectToHost) } } throws: {
        if case ModelError.unreachable(let text) = $0 { text.contains("127.0.0.1:8080") } else { false }
    }
    await #expect { _ = try await reply { _ in answer(404, #"{"error":{"message":"model “small-model” not found"}}"#) } } throws: {
        if case ModelError.failed(let text) = $0 { text.contains("not found") } else { false }
    }
    for wrong in [answer(200, "<html>Hello</html>"), answer(200, #"{"choices":[]}"#), answer(500, ""), answer(302, "")] {
        await #expect { _ = try await reply { _ in wrong } } throws: { if case ModelError.failed = $0 { true } else { false } }
    }
}

@Test func stoppingIsNotAnError() async {
    await #expect(throws: CancellationError.self) { _ = try await reply { _ in throw URLError(.cancelled) } }
    await #expect(throws: CancellationError.self) { _ = try await reply { _ in throw CancellationError() } }
}

@Test func nothingLeavesTheMac() throws {
    #expect(try LocalServerModel(address: address, model: "m").sendsDataOffMac == false)
    #expect(AppleOnDeviceModel().sendsDataOffMac == false)
}

// MARK: The real connection

/// A tiny web server that only this Mac can reach. It sends every visitor on to another address, until the tests end.
private final class Redirector: Sendable {
    let port: UInt16
    private let requests = Mutex<[String]>([])
    /// The first line of each request.
    var visits: [String] { requests.withLock(\.self) }

    init() throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && listen(listener, 5) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        try #require(isListening)
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            while case let visitor = accept(listener, nil, nil), visitor >= 0 {
                var buffer = [UInt8](repeating: 0, count: 65_536)
                let count = read(visitor, &buffer, buffer.count)
                requests.withLock { $0.append(String(decoding: buffer.prefix(max(0, count)), as: UTF8.self).components(separatedBy: "\r\n")[0]) }
                let answer = "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:\(port)/elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                _ = answer.withCString { write(visitor, $0, strlen($0)) }
                close(visitor)
            }
        }
    }
}

@Test func isNotSentOnToAnotherAddress() async throws {
    let server = try Redirector()
    let model = try LocalServerModel(address: #require(URL(string: "http://127.0.0.1:\(server.port)")), model: "m")
    await #expect { _ = try await model.nextAction(for: request) } throws: { if case ModelError.failed = $0 { true } else { false } }
    #expect(server.visits == ["POST /v1/chat/completions HTTP/1.1"])
}
