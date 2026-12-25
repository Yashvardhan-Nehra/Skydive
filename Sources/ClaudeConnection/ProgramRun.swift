import Foundation

/// One start of a command line program that reads one message, answers with lines of JSON and ends.
final class ProgramRun: Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init(_ program: URL, _ arguments: [String], environment: [String: String], folder: URL) throws {
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        // Writing to a program that has just ended would otherwise end this app too.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    deinit { stop() }

    var isRunning: Bool { process.isRunning }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let process = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }

    func send(_ message: Data) throws {
        try input.fileHandleForWriting.write(contentsOf: message)
        try input.fileHandleForWriting.close()
    }

    /// Waits for the first line that `read` accepts. Returns nil if the program ends, is stopped or runs out of time before that.
    func firstLine<Answer: Sendable>(within limit: Duration, _ read: @escaping @Sendable (Data) -> Answer?) async throws -> Answer? {
        let timer = Task { [weak self] in
            try await Task.sleep(for: limit)
            self?.stop()
        }
        defer { timer.cancel() }
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [output] in
                    var rest = Data()
                    while true {
                        // Waits for more, and is empty once the program has ended.
                        let new = output.fileHandleForReading.availableData
                        if new.isEmpty { return continuation.resume(returning: read(rest)) }
                        rest += new
                        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                            let line = rest[..<end]
                            rest = Data(rest[rest.index(after: end)...])
                            if let answer = read(Data(line)) { return continuation.resume(returning: answer) }
                        }
                    }
                }
            }
        } onCancel: { stop() }
        try Task.checkCancellation()
        return answer
    }
}
