import Core
import Foundation
import Testing
@testable import ClaudeConnection

extension ClaudeCredential {
    fileprivate var isKey: Bool { if case .apiKey = self { true } else { false } }
}

@Test(arguments: [
    ("saved", ["ANTHROPIC_API_KEY": "from-environment"], "from-ant", "saved", true),
    (nil, ["ANTHROPIC_API_KEY": " from-environment\n"], "from-ant", "from-environment", true),
    (nil, ["ANTHROPIC_API_KEY": ""], "from-ant", "from-ant", false),
    (nil, [:], "from-ant", "from-ant", false),
] as [(String?, [String: String], String, String, Bool)])
func usesTheFirstCredentialThereIs(saved: String?, environment: [String: String], ant: String, expected: String, isKey: Bool) async throws {
    let credential = try await ClaudeAccess.credential(savedKey: { saved }, environment: environment, antToken: { ant })
    #expect(credential.secret == expected)
    #expect(credential.isKey == isKey)
}

@Test func asksForAKeyWhenThereIsNoCredential() async throws {
    let error = try #require(await #expect(throws: ModelError.self) {
        try await ClaudeAccess.credential(savedKey: { nil }, environment: [:], antToken: { nil })
    })
    guard case .notReady(let text) = error else { Issue.record("Wrong error: \(error)"); return }
    #expect(text.contains("Settings"))
}

/// Another credential could belong to another account, so it is not used in place of a saved key.
@Test func aSavedKeyThatCannotBeReadIsNotReplaced() async {
    await #expect(throws: ModelError.notReady("Locked")) {
        try await ClaudeAccess.credential(savedKey: { throw ModelError.notReady("Locked") }, environment: ["ANTHROPIC_API_KEY": "other"], antToken: { "other" })
    }
}

@Test(arguments: [("  test-key\n", "test-key"), ("test-key", "test-key"), ("", nil), (" \n", nil), ("two words", nil), ("line\r\nbreak", nil), ("kéy", nil)] as [(String, String?)])
func tidiesSecrets(text: String, expected: String?) { #expect(ClaudeAccess.clean(text) == expected) }

// MARK: The ant tool

@Suite(.timeLimit(.minutes(1))) final class AntToolTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ant-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Writes a small script named `ant` in its own folder.
    func tool(_ place: String, _ script: String) throws -> String {
        let file = folder.appending(path: "\(place)/ant")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path())
        return file.path()
    }

    @Test func looksOnThePathAndThenInTheUsualPlaces() throws {
        let home = folder.appending(path: "home").path()
        let bin = folder.appending(path: "bin").path()
        let onPath = try tool("bin", "")
        let installed = try tool("home/.local/bin", "")
        let found = ClaudeAccess.tools("ant", environment: ["PATH": "/usr/bin:\(bin):\(bin)"], home: home)
        #expect(Array(found.prefix(2)) == [onPath, installed])
        #expect(ClaudeAccess.tools("ant", environment: [:], home: home).first == installed)
    }

    @Test func readsTheTokenFromTheRightTool() async throws {
        let apacheAnt = try tool("apache", "echo 'Unknown argument: --access-token'; exit 1")
        let signedOut = try tool("signed-out", "echo 'not signed in' >&2; exit 1")
        let chatty = try tool("chatty", "echo 'Buildfile: build.xml does not exist!'")
        let real = try tool("real", #"[ "$*" = "auth print-credentials --access-token" ] && echo test-token"#)
        #expect(try await ClaudeAccess.accessToken(from: ["/nowhere/ant", apacheAnt, signedOut, chatty, real]) == "test-token")
        #expect(try await ClaudeAccess.accessToken(from: [apacheAnt, signedOut, chatty]) == nil)
        #expect(try await ClaudeAccess.accessToken(from: []) == nil)
    }

    @Test func stopsAToolThatHangs() async throws {
        let started = folder.appending(path: "started")
        let hangs = try tool("hangs", "touch '\(started.path())'; exec sleep 50")
        let search = Task { try await ClaudeAccess.accessToken(from: [hangs]) }
        while !FileManager.default.fileExists(atPath: started.path()) { try await Task.sleep(for: .milliseconds(5)) }
        let start = ContinuousClock.now
        search.cancel()
        await #expect(throws: CancellationError.self) { try await search.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func survivesAStopBeforeTheToolStarts() async throws {
        let hangs = try tool("hangs", "exec sleep 50")
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ClaudeAccess.accessToken(from: [hangs])
        }
        await #expect(throws: CancellationError.self) { try await search.value }
    }
}
