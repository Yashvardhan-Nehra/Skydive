import Core
import Foundation
import Testing
@testable import ClaudeConnection

private let request = ModelRequest(goal: "Send it, “now”", steps: [], screen: .visible(ScreenSnapshot(
    window: FrontWindow(app: AppIdentity(name: "Form", bundleID: "form")),
    elements: [ScreenElement(id: ElementID(1), role: .button, label: "Submit @/etc/hosts")])))

/// Small scripts stand in for the program, so nothing here reaches Claude.
@Suite(.timeLimit(.minutes(1))) final class ClaudeProgramTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claude-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The script finds its own folder in $here.
    func claude(_ script: String) throws -> ClaudeProgram {
        let file = folder.appending(path: "claude")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/sh\nhere='\(folder.path())'\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path())
        return ClaudeProgram(file, modelID: "claude-opus-5-6")
    }
    func note(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }
    func until(_ isTrue: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(10)
        while !isTrue() {
            try #require(ContinuousClock.now < end, "Waited too long")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static let result = #"""
    echo 'A warning that is not JSON'
    echo '{"type":"system","subtype":"init"}'
    echo '{"type":"result","is_error":false,"result":"{\"note\":\"n\",\"action\":\"click\",\"element\":1}","usage":{"input_tokens":3,"cache_read_input_tokens":4,"output_tokens":5}}'
    """#

    @Test func givesTheAnswerAtOnce() async throws {
        let claude = try claude("cat > \"$here/input\"\n\(Self.result)\nexec sleep 50")
        let start = ContinuousClock.now
        let reply = try await claude.nextAction(for: request)
        #expect(reply.action == .click(ElementID(1)) && reply.usage.inputTokens == 7 && reply.usage.outputTokens == 5)
        #expect(ContinuousClock.now - start < .seconds(5))

        let sent = try #require(try JSONSerialization.jsonObject(with: Data(note("input").utf8)) as? [String: Any])
        let message = try #require(sent["message"] as? [String: String])
        #expect(sent["type"] as? String == "user" && message["role"] == "user")
        #expect(message["content"] == ModelPrompt.message(for: request, characterLimit: 16_000))
        #expect(reply.usage.charactersSentOffMac == message["content"]?.count)
    }

    @Test func getsNoToolsAndKeepsNothing() throws {
        let arguments = ClaudeProgram.arguments(modelID: "claude-opus-5-6")
        let tools = try #require(arguments.firstIndex(of: "--tools"))
        #expect(arguments[tools + 1] == "")
        #expect(Set(arguments).isSuperset(of: ["--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence", "claude-opus-5-6"]))
        // Anyone on this Mac can see the arguments of a running program.
        #expect(!arguments.joined().contains(request.goal))

        let environment = ClaudeProgram.environment(from: ["HOME": "/me", "ANTHROPIC_API_KEY": "k", "ANTHROPIC_BASE_URL": "u", "CLAUDE_CODE_USE_BEDROCK": "1", "CLAUDECODE": "1", "PATH": "/bin"])
        #expect(environment["HOME"] == "/me" && environment["PATH"]?.hasPrefix("/bin:") == true)
        #expect(environment.keys.filter { $0.hasPrefix("ANTHROPIC") || $0.hasPrefix("CLAUDE") }.sorted() == ["CLAUDE_CODE_DISABLE_ATTACHMENTS", "CLAUDE_CODE_DISABLE_FILE_MENTIONS"])
    }

    @Test(arguments: [
        ("Not logged in · Please run /login", ModelError.notReady("Your Claude sign-in has ended. Run “claude auth login” in Terminal, then try again.")),
        ("You've hit your limit · resets 3pm", .unreachable("Your Claude plan has reached a limit: “You've hit your limit · resets 3pm”")),
        ("Something else", .failed("Claude could not answer: “Something else”")),
    ])
    func explainsProblems(text: String, expected: ModelError) async throws {
        let claude = try claude("cat > /dev/null\necho '{\"type\":\"result\",\"is_error\":true,\"result\":\"'\"\(text)\"'\"}'")
        await #expect(throws: expected) { try await claude.nextAction(for: request) }
    }

    @Test func explainsAProgramThatDoesNotAnswer() async throws {
        let silent = try claude("cat > /dev/null; exit 1")
        await #expect(throws: ModelError.failed("The “claude” program ended without an answer. Run “claude” in Terminal to see why.")) { try await silent.nextAction(for: request) }
        // It ends before the message is written, which must not end the app.
        let gone = try claude("exit 1")
        await #expect(throws: ModelError.self) { try await gone.nextAction(for: request) }
        let missing = ClaudeProgram(URL(filePath: "/nowhere/claude"), modelID: "claude-opus-5-6")
        guard case .notReady = await #expect(throws: ModelError.self, performing: { try await missing.nextAction(for: request) }) else { Issue.record("should not be ready"); return }
    }

    @Test func aReplyThatCannotBeUsedCountsAsSent() async throws {
        let claude = try claude("cat > /dev/null\necho '{\"type\":\"result\",\"is_error\":false,\"result\":\"Sure!\"}'")
        guard case .badReply(_, let usage) = await #expect(throws: ModelError.self, performing: { try await claude.nextAction(for: request) }) else { Issue.record("should be a bad reply"); return }
        #expect(usage.charactersSentOffMac > 0)
    }

    @Test func stopsAtOnce() async throws {
        let claude = try claude("echo $$ >> \"$here/pids\"; exec sleep 50")
        let step = Task { try await claude.nextAction(for: request) }
        // One that was asked and one for the next step.
        func pids() -> [pid_t] { note("pids").split(separator: "\n").compactMap { pid_t($0) } }
        try await until { pids().count == 2 }
        let start = ContinuousClock.now
        step.cancel()
        await #expect(throws: CancellationError.self) { try await step.value }
        try await until { pids().allSatisfy { kill($0, 0) != 0 } }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func isStartedAheadOfTime() async throws {
        let claude = try claude("echo start >> \"$here/starts\"; read message; echo \"$message\" >> \"$here/messages\"\n\(Self.result)")
        // The way the app calls it.
        let model: any ActionModel = claude
        await model.warmUp()
        await model.warmUp()
        try await until { !note("starts").isEmpty }
        #expect(note("starts") == "start\n" && note("messages").isEmpty)
        _ = try await claude.nextAction(for: request)
        // The second one is for the next step and has been told nothing.
        try await until { note("starts") == "start\nstart\n" }
        #expect(note("messages").split(separator: "\n").count == 1)
    }

    @Test func replacesAStartThatEndedEarly() async throws {
        let claude = try claude("[ -f \"$here/once\" ] || { touch \"$here/once\"; exit 1; }\ncat > /dev/null\n\(Self.result)")
        await claude.warmUp()
        try await until { FileManager.default.fileExists(atPath: folder.appending(path: "once").path()) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await claude.nextAction(for: request).action == .click(ElementID(1)))
    }

    @Test func findsTheProgramThatIsSignedIn() async throws {
        _ = try claude("[ \"$*\" = 'auth status' ] && echo '{}'")
        let signedIn = folder.appending(path: "claude").path()
        #expect(await ClaudeAccess.signedInProgram(among: ["/nowhere/claude", "/usr/bin/false", signedIn]) == signedIn)
        #expect(await ClaudeAccess.signedInProgram(among: ["/usr/bin/false"]) == nil)
    }
}
