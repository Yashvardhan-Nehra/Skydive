import ClaudeConnection
import Commands
import Core
import Engine
import Foundation
import LocalModels
import PretendMac
import Safety

let usage = """
Tries requests on a make-believe Mac. Nothing on the real one is read or touched.

  vp try "<request>" [--model apple] [--start "new tab"] [--no-control]
  vp compare [--model apple,opus,haiku] [--only "<words in a task name>"]

With --no-control, macOS does not let the app read or control others yet.
Models: apple (built into macOS), gemma (on this Mac, with llama.cpp), opus and haiku (Claude, with your plan or a key), or server=<address>,<name>
"""

var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    defer { arguments.removeSubrange(index...(index + 1)) }
    return arguments[index + 1]
}

@MainActor func flag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}

func models(_ names: String) async throws -> [any ActionModel] {
    if names.hasPrefix("server=") {
        let parts = names.dropFirst(7).split(separator: ",", maxSplits: 1).map(String.init)
        guard parts.count == 2, let address = URL(string: parts[0]) else { throw ModelError.notReady("Use server=<address>,<model name>.") }
        return [try LocalServerModel(address: address, model: parts[1])]
    }
    let claude = ["opus": "claude-opus-5-6", "haiku": "claude-haiku-5-5"]
    var models: [any ActionModel] = []
    for name in names.split(separator: ",").map(String.init) {
        if name == "apple" {
            models.append(AppleOnDeviceModel())
        } else if name == "gemma" {
            models.append(GemmaModel())
        } else if let modelID = claude[name] {
            guard let way = await ClaudeAccess.way() else { throw ModelError.notReady("Run “claude auth login” to use your Claude plan, or set ANTHROPIC_API_KEY.") }
            print("\(name): \(way == .key ? "with a key" : "with your Claude plan")")
            models.append(way.model(modelID))
        } else {
            throw ModelError.notReady("There is no model called “\(name)”.")
        }
    }
    return models
}

func run(_ task: PretendTask, with model: any ActionModel, allowsControl: Bool = true, onEvent: @escaping @MainActor @Sendable (RunEvent) -> Void = { _ in }) async -> (RunReport, PretendMac.Result) {
    let mac = PretendMac(startingAt: task.startPage, allowsControl: allowsControl)
    let runner = TaskRunner(commands: InstantCommands(), labels: LabelFinder(), safety: SafetyCheck(),
                            mac: mac, person: PretendPerson(for: task, using: mac), model: model)
    await runner.warmUp()
    let report = await runner.run(task.request, onEvent: onEvent)
    return (report, await mac.result)
}

func seconds(_ duration: Duration?) -> String {
    duration.map { $0.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))) } ?? "-"
}

func compare(_ models: [any ActionModel], only words: String?) async {
    let tasks = PretendTask.all.filter { words == nil || $0.name.localizedCaseInsensitiveContains(words!) }
    for model in models {
        print("\n\(model.name)")
        var reports: [RunReport] = []
        var passed = 0
        for task in tasks {
            let (report, result) = await run(task, with: model)
            let ok = task.passes(result, report)
            passed += ok ? 1 : 0
            reports.append(report)
            print("  \(ok ? "pass" : "FAIL")  \(task.name): \(report.steps.count) steps, first action \(seconds(report.timeToFirstAction)), total \(seconds(report.totalTime))")
            if let words = report.closingWords { print("        \(words)") }
            if !ok { print("        \(report.steps.map(\.summary).joined(separator: " > ")) > \(report.outcome)") }
        }
        let firstActions = reports.compactMap(\.timeToFirstAction).sorted()
        let total = reports.map(\.totalTime).reduce(.zero, +)
        let sent = reports.map(\.usage.charactersSentOffMac).reduce(0, +)
        print("  \(passed) of \(tasks.count) passed. Typical first action \(seconds(firstActions.isEmpty ? nil : firstActions[firstActions.count / 2])). All tasks \(seconds(total)). Characters sent off this Mac: \(sent).")
    }
}

do {
    let chosen = try await models(option("--model") ?? "apple")
    let start = option("--start") ?? "new tab"
    let only = option("--only")
    let allowsControl = !flag("--no-control")
    switch arguments.first {
    case "try" where arguments.count >= 2:
        for request in arguments.dropFirst() {
        let task = PretendTask(request: request, startPage: start)
        let (report, result) = await run(task, with: chosen[0], allowsControl: allowsControl) { print("  \($0)") }
        if let words = report.closingWords { print(words) }
        print("\(report.outcome) in \(seconds(report.totalTime)). Page: \(result.page). Clipboard: \(result.clipboard.isEmpty ? "empty" : result.clipboard)")
        }
    case "compare":
        await compare(chosen, only: only)
    default:
        print(usage)
    }
} catch {
    print(error.localizedDescription)
    exit(1)
}
