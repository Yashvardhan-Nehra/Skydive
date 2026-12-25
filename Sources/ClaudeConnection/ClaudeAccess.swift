import Core
import Foundation
import Security

public enum ClaudeCredential: Sendable, CustomStringConvertible {
    case apiKey(String)
    case accessToken(String)

    var secret: String {
        switch self {
        case .apiKey(let secret), .accessToken(let secret): secret
        }
    }

    /// Never the secret, in case this ends up in a log.
    public var description: String { "Claude credential (hidden)" }
}

/// How Claude is reached.
public enum ClaudeWay: Equatable, Sendable {
    /// Straight to Anthropic's server, with a key or an `ant` sign-in.
    case key
    /// Through the `claude` program at this place, with the person's own Claude plan.
    case plan(URL)

    public func model(_ modelID: String) -> any ActionModel {
        switch self {
        case .key: ClaudeModel(modelID: modelID, credential: ClaudeAccess.credential)
        case .plan(let program): ClaudeProgram(program, modelID: modelID)
        }
    }
}

/// Finds what is needed to sign in to Claude.
public enum ClaudeAccess {
    /// A key comes first, because it is faster. Nil if Claude can't be reached yet.
    public static func way() async -> ClaudeWay? {
        // Asking whether a key is saved, before reading one, spares a Keychain prompt.
        if isKeySaved { return .key }
        if (try? await credential()) != nil { return .key }
        let programs = tools("claude", environment: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
        return await signedInProgram(among: programs).map { .plan(URL(filePath: $0)) }
    }

    static func signedInProgram(among programs: [String]) async -> String? {
        for program in programs where (try? await output(of: program, ["auth", "status"])) != nil { return program }
        return nil
    }

    /// Saves the key in the login Keychain in place of any earlier one.
    public static func saveKey(_ key: String) throws {
        guard let key = clean(key) else {
            throw ModelError.notReady("That is not a whole API key. Copy it again from platform.claude.com.")
        }
        try Keychain.save(key)
    }

    public static func removeKey() throws { try Keychain.remove() }

    /// Looks without reading the key, so macOS never asks for permission here.
    public static var isKeySaved: Bool { Keychain.hasKey }

    public static func credential() async throws -> ClaudeCredential {
        let environment = ProcessInfo.processInfo.environment
        return try await credential(savedKey: Keychain.read, environment: environment) {
            try await accessToken(from: tools("ant", environment: environment, home: NSHomeDirectory()))
        }
    }

    static func credential(savedKey: () throws -> String?, environment: [String: String],
                           antToken: () async throws -> String?) async throws -> ClaudeCredential {
        if let key = try savedKey() { return .apiKey(key) }
        if let key = environment["ANTHROPIC_API_KEY"].flatMap(clean) { return .apiKey(key) }
        if let token = try await antToken() { return .accessToken(token) }
        throw ModelError.notReady("Claude needs a sign-in. Run “claude auth login” in Terminal to use your Claude plan, or add an API key in Settings.")
    }

    /// Drops spaces and line breaks around a secret. Returns nil if what is left can't be one.
    static func clean(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.utf8.allSatisfy { (33...126).contains($0) } ? text : nil
    }
}

// MARK: Command line tools

extension ClaudeAccess {
    /// An app started from the Finder has a short PATH, so this adds the places where tools are usually installed.
    static func folders(environment: [String: String], home: String) -> [String] {
        let folders = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/go/bin"]
        var seen: Set<String> = []
        return folders.filter { seen.insert($0).inserted }
    }

    static func tools(_ name: String, environment: [String: String], home: String) -> [String] {
        folders(environment: environment, home: home).map { "\($0)/\(name)" }.filter(FileManager.default.isExecutableFile)
    }

    /// Tries each in turn, because Apache Ant has the same name and only prints an error here.
    static func accessToken(from tools: [String]) async throws -> String? {
        for tool in tools {
            if let token = try await output(of: tool, ["auth", "print-credentials", "--access-token"]).flatMap(clean) { return token }
        }
        return nil
    }

    /// Nil if the tool reports a problem.
    private static func output(of tool: String, _ arguments: [String]) async throws -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let status = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                    // It may go online to renew the sign-in, which must not hold the person up for long.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 10) { process.terminate() }
                    if Task.isCancelled { process.terminate() }
                } catch {
                    continuation.resume(returning: -1)
                }
            }
        } onCancel: {
            // Terminating a process that has not started would crash.
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard status == 0, let data = try? output.fileHandleForReading.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: The Keychain

/// The login Keychain, which never syncs with iCloud, so the key stays on this Mac.
private enum Keychain {
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "VoicePilot", kSecAttrAccount: "Claude API key"]
    }

    static var hasKey: Bool { SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess }

    static func read() throws -> String? {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else {
            throw ModelError.notReady("Your saved Claude key could not be read. Allow it when macOS asks, or save the key again in Settings.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Adds a new item instead of changing the old one, so the app that saves the key may also read it.
    static func save(_ key: String) throws {
        try remove()
        var new = item
        new[kSecValueData] = Data(key.utf8)
        try check(SecItemAdd(new as CFDictionary, nil), "saved in")
    }

    static func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status, "removed from") }
    }

    private static func check(_ status: OSStatus, _ verb: String) throws {
        guard status != errSecSuccess else { return }
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)."
        throw ModelError.failed("The Claude key could not be \(verb) the Keychain. \(reason)")
    }
}
