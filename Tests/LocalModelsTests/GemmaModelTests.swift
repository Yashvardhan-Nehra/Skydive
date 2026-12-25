import Core
import Foundation
@testable import LocalModels
import Testing

/// Stands in for llama.cpp: loads for a moment, then answers everyone who has the key. It notes each start, and "crash" as a request ends it.
private let pretendProgram = """
#!/usr/bin/python3
import http.server, json, os, sys, time
port = int(sys.argv[sys.argv.index('--port') + 1])
open(os.path.join(os.path.dirname(sys.argv[0]), 'starts'), 'a').write('%d\\n' % os.getpid())
ready = time.time() + 0.3
class Server(http.server.BaseHTTPRequestHandler):
    def answer(self, status, body=b'{}'):
        self.send_response(status); self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self): self.answer(200 if time.time() > ready else 503)
    def do_POST(self):
        asked = self.rfile.read(int(self.headers['Content-Length'])).decode()
        if self.headers['Authorization'] != 'Bearer ' + os.environ['LLAMA_API_KEY']: return self.answer(401)
        if 'crash' in asked: os._exit(1)
        self.answer(200, json.dumps({'choices': [{'message': {'content': '{"note":"","action":"click","element":1}'}}]}).encode())
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('127.0.0.1', port), Server).serve_forever()
"""

/// A folder with the pretend program and empty model files, gone after the test.
private final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "gemma-\(UUID().uuidString)")
    let files: GemmaFiles
    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        files = GemmaFiles(program: url.appending(path: "server"), model: url.appending(path: "model file.gguf"), draft: url.appending(path: "draft.gguf"))
        for file in [files.model, files.draft] { try Data().write(to: file) }
        try Data(pretendProgram.utf8).write(to: url.appending(path: "server"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.appending(path: "server").path())
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    /// The process number of each start.
    var starts: [pid_t] { ((try? String(contentsOf: url.appending(path: "starts"), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) } }
}

private func request(_ goal: String) -> ModelRequest {
    ModelRequest(goal: goal, steps: [], screen: .visible(ScreenSnapshot(window: FrontWindow(app: AppIdentity(name: "Browser", bundleID: "example.browser")),
                                                                        elements: [ScreenElement(id: ElementID(1), role: .button, label: "Submit")])))
}

private func isGone(_ process: pid_t) async -> Bool {
    for _ in 0..<60 {
        if kill(process, 0) != 0 { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return false
}

@Test func gemmaStartsOnceAndStops() async throws {
    let folder = try Folder()
    let gemma = GemmaModel(files: folder.files)
    #expect(await !gemma.isRunning)
    async let warm: Void = gemma.warmUp()
    #expect(try await gemma.nextAction(for: request("Submit it")).action == .click(ElementID(1)))
    await warm
    _ = try await gemma.nextAction(for: request("Submit it"))
    #expect(folder.starts.count == 1)
    await gemma.stop()
    #expect(await isGone(try #require(folder.starts.first)))
    _ = try await gemma.nextAction(for: request("Submit it"))
    #expect(folder.starts.count == 2)
    await gemma.stop()
}

@Test func gemmaStopsWhenNobodyNeedsIt() async throws {
    let folder = try Folder()
    let gemma = GemmaModel(files: folder.files, idleLimit: .milliseconds(200))
    _ = try await gemma.nextAction(for: request("Submit it"))
    #expect(await isGone(try #require(folder.starts.first)))
}

/// Holding the key loads Gemma, but "scroll down" never asks it anything.
@Test func gemmaStopsAfterRequestsThatNeedNoAI() async throws {
    let folder = try Folder()
    let gemma = GemmaModel(files: folder.files, idleLimit: .milliseconds(200))
    await gemma.warmUp()
    await gemma.warmUp()
    #expect(folder.starts.count == 1)
    #expect(await isGone(try #require(folder.starts.first)))
    #expect(await !gemma.isRunning)
}

@Test func gemmaGoesAwayWithTheApp() async throws {
    let folder = try Folder()
    var gemma: GemmaModel? = GemmaModel(files: folder.files)
    _ = try await gemma?.nextAction(for: request("Submit it"))
    gemma = nil
    #expect(await isGone(try #require(folder.starts.first)))
}

@Test func gemmaStartsAgainAfterACrash() async throws {
    let folder = try Folder()
    let gemma = GemmaModel(files: folder.files)
    await #expect { _ = try await gemma.nextAction(for: request("crash")) } throws: { if case ModelError.unreachable = $0 { true } else { false } }
    #expect(try await gemma.nextAction(for: request("Submit it")).action == .click(ElementID(1)))
    #expect(folder.starts.count == 2)
    await gemma.stop()
}

@Test func stoppingARequestDoesNotWaitForGemma() async throws {
    let folder = try Folder()
    let gemma = GemmaModel(files: folder.files)
    let task = Task { try await gemma.nextAction(for: request("Submit it")) }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    await gemma.stop()
}

@Test func saysWhatGemmaNeeds() throws {
    let folder = try Folder()
    #expect(folder.files.problem == nil)
    var files = folder.files
    files.program = nil
    #expect(files.problem?.contains("brew install llama.cpp") == true)
    files = folder.files
    files.model = folder.url.appending(path: "nowhere.gguf")
    #expect(files.problem?.contains("nowhere.gguf") == true)
}
