import Core
import Foundation
import Synchronization
import Testing
@testable import ClaudeConnection

private let page = ScreenSnapshot(
    window: FrontWindow(app: AppIdentity(name: "Safari", bundleID: "com.apple.Safari"), url: URL(string: "https://example.com/form")),
    title: "Form",
    elements: [
        ScreenElement(id: ElementID(1), role: .button, label: "Submit"),
        ScreenElement(id: ElementID(2), role: .text, label: "Costs 5 € / month\\n \"quoted\""),
    ])

private let request = ModelRequest(
    goal: "Send the “form”",
    steps: [StepRecord(action: .openApp("Safari"), summary: "Open Safari", result: .worked(""))],
    screen: .visible(page))

private let clickSubmit = #"{"note":"It sends the form","action":"click","element":1}"#

/// A reply in the documented shape, with a thinking block first.
private func reply(_ text: String?, stop: String = "end_turn") -> FakeClaude.Answer {
    var content: [[String: Any]] = [["type": "thinking", "thinking": "", "signature": "abc"]]
    if let text { content.append(["type": "text", "text": text]) }
    let body: [String: Any] = [
        "id": "msg_test", "type": "message", "role": "assistant", "model": "claude-opus-5-6", "content": content,
        "stop_reason": stop, "stop_sequence": NSNull(), "stop_details": NSNull(),
        "usage": ["input_tokens": 1_200, "output_tokens": 85, "cache_read_input_tokens": 0, "service_tier": "standard"],
    ]
    return .http(200, String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self))
}

/// An error in the documented shape.
private func problem(_ status: Int, _ type: String = "api_error", code: String? = nil, message: String = "Something", retryAfter: String? = nil) -> FakeClaude.Answer {
    let details = code.map { #","details":{"error_code":"\#($0)"}"# } ?? ""
    return .http(status, #"{"type":"error","error":{"type":"\#(type)","message":"\#(message)"\#(details)},"request_id":"req_test"}"#,
                 retryAfter.map { ["Retry-After": $0] } ?? [:])
}

/// Stands in for the internet: gives its answers in order and keeps what was sent.
private final class FakeClaude: Sendable {
    enum Answer: Sendable {
        case http(Int, String, [String: String] = [:])
        case fails(URLError.Code)
        case hangs
    }
    private struct State {
        var answers: [Answer]
        var sent: [URLRequest] = []
        var waits: [Duration] = []
    }
    private let state: Mutex<State>

    init(_ answers: Answer...) { state = Mutex(State(answers: answers)) }

    var sent: [URLRequest] { state.withLock { $0.sent } }
    var waits: [Duration] { state.withLock { $0.waits } }

    func model(_ id: String = "claude-opus-5-6", _ credential: ClaudeCredential = .apiKey("test-key"),
               wait: (@Sendable (Duration) async throws -> Void)? = nil) -> ClaudeModel {
        ClaudeModel(modelID: id, credential: { credential }, send: { request in
            let answer = self.state.withLock { state in
                state.sent.append(request)
                return state.answers.isEmpty ? nil : state.answers.removeFirst()
            }
            switch try #require(answer, "Sent more often than expected") {
            case .http(let status, let body, let headers):
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!)
            case .fails(let code):
                throw URLError(code)
            case .hangs:
                // URLSession reports a cancelled task this way.
                do { try await Task.sleep(for: .seconds(50)) } catch { throw URLError(.cancelled) }
                throw URLError(.timedOut)
            }
        }, wait: wait ?? { delay in self.state.withLock { $0.waits.append(delay) } })
    }

    /// The error from one step.
    func error(_ id: String = "claude-opus-5-6", _ credential: ClaudeCredential = .apiKey("test-key")) async throws -> ModelError {
        try #require(await #expect(throws: ModelError.self) { try await self.model(id, credential).nextAction(for: request) })
    }
}

private enum Kind { case notReady, unreachable, badReply, refused, failed }

extension ModelError {
    fileprivate var kind: Kind {
        switch self {
        case .notReady: .notReady
        case .unreachable: .unreachable
        case .badReply: .badReply
        case .refused: .refused
        case .failed: .failed
        }
    }
}

// MARK: What is sent

@Test(arguments: ["claude-opus-5-6", "claude-haiku-5-5"], [ClaudeCredential.apiKey("test-key"), .accessToken("test-token")])
func sendsExactlyThis(modelID: String, credential: ClaudeCredential) async throws {
    let claude = FakeClaude(reply(clickSubmit))
    _ = try await claude.model(modelID, credential).nextAction(for: request)

    let sent = try #require(claude.sent.first)
    #expect(claude.sent.count == 1)
    #expect(sent.url?.absoluteString == "https://api.anthropic.com/v1/messages")
    #expect(sent.httpMethod == "POST")

    var headers = ["content-type": "application/json", "anthropic-version": "2026-10-21"]
    var body: [String: Any] = [
        "model": modelID,
        "max_tokens": 8_000,
        "system": ModelPrompt.rules,
        "messages": [["role": "user", "content": ModelPrompt.message(for: request, characterLimit: 16_000)]],
        "output_config": [
            "effort": "low",
            "format": ["type": "json_schema", "schema": try JSONSerialization.jsonObject(with: Data(ActionCodec.schema.utf8))],
        ],
    ]
    switch credential {
    case .apiKey: headers["x-api-key"] = "test-key"
    case .accessToken: headers["authorization"] = "Bearer test-token"
    }
    if modelID == "claude-opus-5-6" {
        headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
        body["fallbacks"] = "default"
    }
    let sentHeaders = Dictionary(uniqueKeysWithValues: (sent.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) })
    #expect(sentHeaders == headers)
    let data = try #require(sent.httpBody)
    #expect(try JSONSerialization.jsonObject(with: data) as? NSDictionary == body as NSDictionary)
    // Claude compiles a changed schema again, so even the order of its fields has to stay the same.
    #expect(String(decoding: data, as: UTF8.self).contains(ActionCodec.schema))
}

/// Claude answers 400 to every request if the shared schema gains a keyword outside this list.
@Test func schemaStaysWithinWhatClaudeAccepts() throws {
    func check(_ schema: [String: Any]) {
        let accepted: Set = ["type", "description", "enum", "const", "anyOf", "allOf", "properties", "required", "additionalProperties", "items"]
        #expect(accepted.isSuperset(of: schema.keys))
        if schema["type"] as? String == "object" { #expect(schema["additionalProperties"] as? Bool == false) }
        for part in (schema["properties"] as? [String: [String: Any]] ?? [:]).values { check(part) }
        if let items = schema["items"] as? [String: Any] { check(items) }
    }
    check(try #require(try JSONSerialization.jsonObject(with: Data(ActionCodec.schema.utf8)) as? [String: Any]))
}

@Test(arguments: [("claude-opus-5-6", "Claude Opus 5.6"), ("claude-haiku-5-5", "Claude Haiku 5.5"),
                  ("claude-fable-5", "Claude Fable 5"), ("claude-haiku-4-5-20251001", "Claude Haiku 4.5")])
func hasAReadableName(modelID: String, name: String) {
    let model = FakeClaude().model(modelID)
    #expect(model.name == name)
    #expect(model.sendsDataOffMac)
}

// MARK: What comes back

@Test func readsTheActionAndUsage() async throws {
    let answer = try await FakeClaude(reply(clickSubmit)).model().nextAction(for: request)
    let characters = ModelPrompt.message(for: request, characterLimit: 16_000).count
    #expect(answer == ModelReply(action: .click(ElementID(1)), note: "It sends the form",
                                 usage: ModelUsage(inputTokens: 1_200, outputTokens: 85, charactersSentOffMac: characters)))
}

/// When a stand-in model finishes the job, its answer follows whatever the first model left behind.
@Test func readsTheLastTextAndIgnoresUnknownBlocks() async throws {
    let body = #"""
    {"content":[
        {"type":"text","text":"{\"note\":\"half"},
        {"type":"fallback","from":{"model":"claude-opus-5-6"},"to":{"model":"claude-opus-4-8"}},
        {"type":"text","text":"{\"note\":\"n\",\"action\":\"finish\",\"text\":\"Sent\"}"},
        {"type":"new_kind"}],
     "stop_reason":"end_turn"}
    """#
    let answer = try await FakeClaude(.http(200, body)).model().nextAction(for: request)
    #expect(answer.action == .finish("Sent"))
}

@Test func checksElementsAgainstTheVisibleScreen() async throws {
    let missing = #"{"note":"n","action":"click","element":9}"#
    let problem = try await FakeClaude(reply(missing)).error()
    guard case .badReply(_, let usage) = problem else { Issue.record("should be a bad reply"); return }
    // The text left this Mac all the same.
    #expect(usage.inputTokens == 1_200 && usage.outputTokens == 85 && usage.charactersSentOffMac > 0)

    let hidden = ModelRequest(goal: "g", steps: [], screen: .hidden("1Password is private"))
    await #expect(throws: ModelError.self) { try await FakeClaude(reply(clickSubmit)).model().nextAction(for: hidden) }
}

@Test(arguments: [
    ("end_turn", nil, Kind.badReply), ("end_turn", "no JSON", .badReply),
    ("max_tokens", #"{"note":"n","act"#, .badReply), ("max_tokens", nil, .badReply), ("model_context_window_exceeded", nil, .badReply),
    ("schema_enforcement_failed", clickSubmit, .badReply), ("refusal", nil, .refused), ("refusal", clickSubmit, .refused),
    ("tool_use", clickSubmit, .failed), ("pause_turn", clickSubmit, .failed), ("something_new", clickSubmit, .failed),
] as [(String, String?, Kind)])
fileprivate func neverUsesAnUnfinishedReply(stop: String, text: String?, kind: Kind) async throws {
    let claude = FakeClaude(reply(text, stop: stop))
    #expect(try await claude.error().kind == kind)
    #expect(claude.sent.count == 1)
}

@Test func unreadableRepliesFail() async throws {
    #expect(try await FakeClaude(.http(200, "<html>Sign in to Wi-Fi</html>")).error().kind == .failed)
}

// MARK: Errors

@Test(arguments: [
    (400, "invalid_request_error", Kind.notReady), (401, "authentication_error", .notReady), (402, "billing_error", .notReady),
    (403, "permission_error", .notReady), (404, "not_found_error", .notReady), (413, "request_too_large", .failed),
    (302, "", .failed), (500, "api_error", .unreachable), (504, "timeout_error", .unreachable),
] as [(Int, String, Kind)])
fileprivate func otherErrorsAreNotRetried(status: Int, type: String, kind: Kind) async throws {
    let claude = FakeClaude(problem(status, type))
    #expect(try await claude.error().kind == kind)
    #expect(claude.sent.count == 1)

    let notFromTheAPI = FakeClaude(.http(status, "<html>Blocked</html>"))
    #expect(try await notFromTheAPI.error().kind == kind)
}

/// The API has no code for this, so its own sentence has to reach the person.
@Test func saysWhenDataRetentionRulesOutTheModel() async throws {
    let reason = "In order to access this model, your organization or workspace must have data retention enabled."
    let error = try await FakeClaude(problem(400, "invalid_request_error", message: reason)).error()
    #expect(error.kind == .notReady)
    #expect(error.localizedDescription.contains(reason))
    #expect(error.localizedDescription.contains("Claude Opus 5.6"))
}

@Test func adviceFitsTheKindOfCredential() async throws {
    let forKey = try await FakeClaude(problem(401)).error("claude-opus-5-6", .apiKey("test-key"))
    let forToken = try await FakeClaude(problem(401)).error("claude-opus-5-6", .accessToken("test-token"))
    #expect(forKey != forToken)
}

@Test(arguments: [400, 401, 402, 403, 404, 418, 429, 500, 529], [ClaudeCredential.apiKey("test-secret"), .accessToken("test-secret")])
func neverShowsTheCredential(status: Int, credential: ClaudeCredential) async throws {
    let answer = problem(status, message: "Bad header test-secret", retryAfter: "60")
    let error = try await FakeClaude(answer).error("claude-opus-5-6", credential)
    #expect(!"\(error) \(error.localizedDescription)".contains("test-secret"))
    #expect(!"\(credential) \(String(reflecting: credential))".contains("test-secret"))
}

@Test(arguments: [
    URLError.Code.notConnectedToInternet, .dataNotAllowed, .timedOut, .cannotFindHost, .cannotConnectToHost, .secureConnectionFailed,
])
func connectionProblemsAreNotRetried(code: URLError.Code) async throws {
    let claude = FakeClaude(.fails(code))
    #expect(try await claude.error().kind == .unreachable)
    #expect(claude.sent.count == 1)
}

// MARK: Trying again

@Test func waitsAsLongAsClaudeAsks() async throws {
    let claude = FakeClaude(problem(429, retryAfter: "2"), problem(529, retryAfter: "1.5"), reply(clickSubmit))
    let answer = try await claude.model().nextAction(for: request)
    #expect(answer.action == .click(ElementID(1)))
    #expect(claude.waits == [.seconds(2), .seconds(1.5)])
    #expect(Set(claude.sent.map(\.httpBody)).count == 1)
    #expect(answer.usage.charactersSentOffMac == 3 * ModelPrompt.message(for: request, characterLimit: 16_000).count)
}

@Test(arguments: [429, 529])
func givesUpAfterTwoRetries(status: Int) async throws {
    let claude = FakeClaude(problem(status), problem(status), problem(status))
    #expect(try await claude.error().kind == .unreachable)
    #expect(claude.sent.count == 3)
    #expect(claude.waits.count == 2 && claude.waits.allSatisfy { $0 > .zero && $0 <= .seconds(1) })
}

@Test(arguments: ["11", "3600", "1e300", "inf", "nan"])
func doesNotKeepThePersonWaitingLong(retryAfter: String) async throws {
    let claude = FakeClaude(problem(429, retryAfter: retryAfter))
    #expect(try await claude.error().kind == .unreachable)
    #expect(claude.sent.count == 1 && claude.waits.isEmpty)
}

@Test func aSpendingLimitIsNotRetried() async throws {
    let claude = FakeClaude(problem(429, "rate_limit_error", code: "enforced_spend_limit_reached", retryAfter: "1"))
    #expect(try await claude.error().kind == .notReady)
    #expect(claude.sent.count == 1)
}

@Test func aConnectionThatClosedWhileIdleIsOpenedAgain() async throws {
    let claude = FakeClaude(.fails(.networkConnectionLost), reply(clickSubmit))
    #expect(try await claude.model().nextAction(for: request).action == .click(ElementID(1)))

    let gone = FakeClaude(.fails(.networkConnectionLost), .fails(.networkConnectionLost), .fails(.networkConnectionLost))
    #expect(try await gone.error().kind == .unreachable)
    #expect(gone.sent.count == 3)
}

// MARK: Stopping

@Test(.timeLimit(.minutes(1))) func stopsWhileClaudeIsThinking() async throws {
    let claude = FakeClaude(.hangs)
    let step = Task { try await claude.model().nextAction(for: request) }
    while claude.sent.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
    let start = ContinuousClock.now
    step.cancel()
    await #expect(throws: CancellationError.self) { try await step.value }
    #expect(ContinuousClock.now - start < .seconds(5))
}

@Test(.timeLimit(.minutes(1))) func stopsWhileWaitingToTryAgain() async throws {
    let claude = FakeClaude(problem(529, retryAfter: "10"))
    let step = Task { try await claude.model(wait: { try await Task.sleep(for: $0) }).nextAction(for: request) }
    while claude.sent.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
    let start = ContinuousClock.now
    step.cancel()
    await #expect(throws: CancellationError.self) { try await step.value }
    #expect(ContinuousClock.now - start < .seconds(5))
    #expect(claude.sent.count == 1)
}

@Test func connectsEarlyWithoutAKeyOrText() async throws {
    let claude = FakeClaude(reply(clickSubmit))
    await claude.model().warmUp()
    let request = try #require(claude.sent.first)
    #expect(request.httpMethod == "HEAD" && request.httpBody == nil)
    #expect(request.value(forHTTPHeaderField: "x-api-key") == nil && request.value(forHTTPHeaderField: "authorization") == nil)
}

@Test func sendsNothingAfterAStop() async {
    let claude = FakeClaude()
    let step = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await claude.model().nextAction(for: request)
    }
    await #expect(throws: CancellationError.self) { try await step.value }
    #expect(claude.sent.isEmpty)
}

@Test func missingCredentialsStopTheStep() async {
    let claude = FakeClaude()
    let model = ClaudeModel(modelID: "claude-opus-5-6", credential: { throw ModelError.notReady("Add a key") },
                            send: { _ in throw URLError(.unknown) }, wait: { _ in })
    await #expect(throws: ModelError.notReady("Add a key")) { try await model.nextAction(for: request) }
    #expect(claude.sent.isEmpty)
}
