import Core
import Foundation

/// Gemma 4 12B, run by llama.cpp on this Mac. It starts when it is needed and stops after a while without work, to free its 10 GB of memory.
public actor GemmaModel: ActionModel {
    public nonisolated let name = "Gemma 4 12B"
    public nonisolated let sendsDataOffMac = false

    private let files: GemmaFiles
    private let idleLimit: Duration
    private var server: GemmaServer?
    private var idle: Task<Void, Never>?
    private var jobs = 0

    public init() { self.init(files: .installed) }

    init(files: GemmaFiles, idleLimit: Duration = .seconds(120)) {
        self.files = files
        self.idleLimit = idleLimit
    }

    /// What to do before this model can be used. Nil when it is ready.
    public static var problem: String? { GemmaFiles.installed.problem }

    /// Loads the model while the person is still speaking, and lets it read the rules, which are the same for every request.
    public func warmUp() async {
        startJob()
        defer { endJob() }
        guard let server = try? await ready(), !server.knowsTheRules else { return }
        server.knowsTheRules = true
        await server.model.readRules()
    }

    public func nextAction(for request: ModelRequest) async throws -> ModelReply {
        startJob()
        defer { endJob() }
        let server = try await ready()
        do {
            return try await server.model.nextAction(for: request)
        } catch ModelError.unreachable {
            // It crashed or hangs, so the next request starts it again.
            if self.server === server { stop() }
            throw ModelError.unreachable("Gemma stopped answering. Try again. If that keeps happening, close some apps to free memory.")
        }
    }

    public func stop() {
        idle?.cancel()
        server?.stop()
        server = nil
    }

    var isRunning: Bool { server?.isRunning == true }

    /// Starts the server if needed and waits until the model is loaded. Stopping the request ends the wait, not the start.
    private func ready() async throws -> GemmaServer {
        if let problem = files.problem { throw ModelError.notReady(problem) }
        let server: GemmaServer
        if let running = self.server, running.isRunning { server = running } else {
            do { server = try GemmaServer(files) } catch { throw ModelError.notReady("Gemma could not be started. Run “llama-server --version” in Terminal to check llama.cpp.") }
            self.server = server
        }
        let started = ContinuousClock.now
        while !server.isLoaded {
            guard server.isRunning, ContinuousClock.now - started < .seconds(90) else {
                server.stop()
                if self.server === server { self.server = nil }
                throw ModelError.unreachable("Gemma could not be loaded. Close some apps to free memory, then try again.")
            }
            if await server.model.isLoaded() { server.isLoaded = true } else { try await Task.sleep(for: .milliseconds(100)) }
        }
        return server
    }

    private func startJob() {
        jobs += 1
        idle?.cancel()
    }

    /// The countdown starts after every job, also one that needed nothing from Gemma, and never while another one runs.
    private func endJob() {
        jobs -= 1
        guard jobs == 0, server != nil else { return }
        idle = Task { [idleLimit, weak self] in
            guard (try? await Task.sleep(for: idleLimit)) != nil else { return }
            await self?.stop()
        }
    }
}

/// Where the program and the model are.
struct GemmaFiles: Sendable {
    var program: URL?
    var model: URL
    /// A small helper model that guesses the next words, which makes the big one faster.
    var draft: URL

    static var installed: GemmaFiles {
        let folder = URL.applicationSupportDirectory.appending(path: "VoicePilot/Models")
        let program = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"].first(where: FileManager.default.isExecutableFile)
        return GemmaFiles(program: program.map { URL(filePath: $0) }, model: folder.appending(path: "gemma-4-12B-it-Q4_0.gguf"),
                          draft: folder.appending(path: "mtp-gemma-4-12B-it-Q4_0.gguf"))
    }

    var problem: String? {
        if program == nil { return "Gemma needs llama.cpp. Run “brew install llama.cpp” in Terminal." }
        let missing = [model, draft].first { !FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
        return missing.map { "“\($0.lastPathComponent)” is missing from the Models folder of VoicePilot in Application Support." }
    }
}

/// One run of llama.cpp's server. Only this Mac can reach it, and only with a key that is new each time, so no web page can use it.
private final class GemmaServer {
    let model: LocalServerModel
    var isLoaded = false
    var knowsTheRules = false
    private let process = Process()
    private let lifeline = Pipe()

    /// Ends the program once the other end of the lifeline closes. That happens even if this app crashes, so the memory never stays taken.
    private static let guardian = """
    exec 3<&0
    "$@" </dev/null 3<&- &
    child=$!
    (cat <&3 >/dev/null; kill $child; sleep 3; kill -9 $child) 2>/dev/null &
    guard=$!
    exec 3<&-
    wait $child
    kill $guard 2>/dev/null
    """

    init(_ files: GemmaFiles) throws {
        guard let program = files.program, let port = Self.freePort(), let address = URL(string: "http://127.0.0.1:\(port)") else { throw CocoaError(.fileNoSuchFile) }
        let key = UUID().uuidString
        model = try LocalServerModel(address: address, model: "gemma", key: key)
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", Self.guardian, "sh", program.path(percentEncoded: false)] + Self.arguments(files, port: port)
        // The key is not among the arguments, because every program can read those.
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory(), "LLAMA_API_KEY": key]
        process.standardInput = lifeline
        // Its log is not kept, so nothing about the screen ends up in a file.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        try? lifeline.fileHandleForReading.close()
    }

    var isRunning: Bool { process.isRunning }
    func stop() { try? lifeline.fileHandleForWriting.close() }
    // A running Process keeps its pipe open, so letting go is not enough.
    deinit { stop() }

    private static func arguments(_ files: GemmaFiles, port: Int) -> [String] {
        ["--model", files.model.path(percentEncoded: false), "--spec-type", "draft-mtp", "--model-draft", files.draft.path(percentEncoded: false),
         "--alias", "gemma", "--host", "127.0.0.1", "--port", String(port), "--offline",
         "--gpu-layers", "all", "--ctx-size", "8192", "--parallel", "1", "--cache-ram", "512",
         // Long thinking would make every step slow.
         "--reasoning", "off", "--no-ui", "--no-slots"]
    }

    /// A port that nothing uses at the moment.
    private static func freePort() -> Int? {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isBound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) == 0 && getsockname(listener, $0, &size) == 0 }
        }
        return isBound ? Int(UInt16(bigEndian: address.sin_port)) : nil
    }
}
