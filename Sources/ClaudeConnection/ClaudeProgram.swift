import Core
import Foundation

/// Asks Claude through `claude`, the official Claude Code program, signed in with the person's own Claude plan.
///
/// This app never sees that sign-in. It is for the person's own requests only, because Anthropic does not allow
/// an app to send other people's requests through a plan.
public actor ClaudeProgram: ActionModel {
    public nonisolated let name: String
    public nonisolated let sendsDataOffMac = true

    private let start: @Sendable () throws -> ProgramRun
    /// Started ahead of time, so that a step does not have to wait for that.
    private var spare: ProgramRun?

    public init(_ program: URL, modelID: String) {
        name = ClaudeModel.name(of: modelID)
        start = {
            // An empty folder of its own, so that nothing of the person's is in reach.
            let folder = FileManager.default.temporaryDirectory.appending(path: "VoicePilot-claude")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try ProgramRun(program, Self.arguments(modelID: modelID), environment: Self.environment(from: ProcessInfo.processInfo.environment), folder: folder)
        }
    }

    // Without "async", Swift would call the empty default of the protocol instead.
    public func warmUp() async { prepare() }

    private func prepare() {
        guard spare?.isRunning != true else { return }
        spare = try? start()
        Task { [weak spare] in
            try? await Task.sleep(for: .seconds(60))
            if let spare { drop(spare) }
        }
    }

    /// Ends a start that nobody needed.
    private func drop(_ unused: ProgramRun) { if spare === unused { spare = nil } }

    public func nextAction(for request: ModelRequest) async throws -> ModelReply {
        let message = ModelPrompt.message(for: request, characterLimit: 16_000)
        try Task.checkCancellation()
        let run: ProgramRun
        do {
            run = try spare.flatMap { $0.isRunning ? $0 : nil } ?? start()
            spare = nil
            try run.send(JSONEncoder().encode(ProgramMessage(text: message)) + Data("\n".utf8))
        } catch {
            throw ModelError.notReady("The “claude” program could not be started. Run “claude --version” in Terminal to check it.")
        }
        prepare()
        let started = ContinuousClock.now
        let limit = Duration.seconds(60)
        let found: ProgramReply?
        do {
            found = try await run.firstLine(within: limit, ProgramReply.init)
        } catch {
            // Stopped, so there is no next step.
            spare = nil
            throw error
        }
        guard let reply = found else {
            throw ContinuousClock.now - started < limit ? ModelError.failed("The “claude” program ended without an answer. Run “claude” in Terminal to see why.")
                : .unreachable("Claude took too long to answer. Try again.")
        }
        return try ModelReply(reply.answer(), to: request, usage: ModelUsage(
            inputTokens: reply.usage?.input ?? 0, outputTokens: reply.usage?.output_tokens ?? 0, charactersSentOffMac: message.count))
    }

    // MARK: Starting the program

    static func arguments(modelID: String) -> [String] {
        ["--print", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
         "--model", modelID, "--effort", "low", "--system-prompt", instructions,
         // It may only answer: no tools, and none of the person's own additions such as hooks and servers.
         "--tools", "", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--max-turns", "1",
         // Otherwise it would keep what was on screen in a file.
         "--no-session-persistence"]
    }

    private static let instructions = ModelPrompt.rules + "\n\nReply with the JSON object alone. It has to fit this JSON schema:\n" + ActionCodec.schema

    static func environment(from mine: [String: String]) -> [String: String] {
        // Keys and settings meant for something else must not replace the person's plan.
        var environment = mine.filter { !$0.key.hasPrefix("ANTHROPIC_") && !$0.key.hasPrefix("CLAUDE") }
        environment["PATH"] = ClaudeAccess.folders(environment: mine, home: NSHomeDirectory()).joined(separator: ":")
        // Text on a page such as “@/etc/hosts” must not make the program add that file.
        environment["CLAUDE_CODE_DISABLE_ATTACHMENTS"] = "1"
        environment["CLAUDE_CODE_DISABLE_FILE_MENTIONS"] = "1"
        environment["DISABLE_AUTOUPDATER"] = "1"
        return environment
    }
}

private struct ProgramMessage: Encodable {
    struct Message: Encodable { var role = "user", content: String }
    var type = "user"
    var message: Message
    init(text: String) { message = Message(content: text) }
}

/// The last line that the program writes.
struct ProgramReply: Decodable, Sendable {
    struct Usage: Decodable {
        var input_tokens, cache_creation_input_tokens, cache_read_input_tokens, output_tokens: Int?
        var input: Int { [input_tokens, cache_creation_input_tokens, cache_read_input_tokens].compactMap(\.self).reduce(0, +) }
    }
    var type: String
    var is_error: Bool?
    var result: String?
    var usage: Usage?

    /// Nil for the lines before it.
    init?(_ line: Data) {
        guard let reply = try? JSONDecoder().decode(Self.self, from: line), reply.type == "result" else { return nil }
        self = reply
    }

    func answer() throws -> String {
        if let result, is_error != true { return result }
        let reason = result?.oneLine(limit: 200) ?? ""
        let words = reason.lowercased()
        if words.contains("/login") || words.contains("logged in") {
            throw ModelError.notReady("Your Claude sign-in has ended. Run “claude auth login” in Terminal, then try again.")
        }
        if words.contains("limit") { throw ModelError.unreachable("Your Claude plan has reached a limit: “\(reason)”") }
        throw ModelError.failed(reason.isEmpty ? "Claude stopped before it had an answer. Try again." : "Claude could not answer: “\(reason)”")
    }
}
