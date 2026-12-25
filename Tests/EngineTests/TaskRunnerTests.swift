import Core
import Engine
import Foundation
import Synchronization
import Testing

// MARK: Stand-ins

let chrome = AppIdentity(name: "Chrome", bundleID: "chrome")
let vault = AppIdentity(name: "Vault", bundleID: "vault")

func screen(_ labels: String..., app: AppIdentity = chrome) -> ScreenSnapshot {
    ScreenSnapshot(window: FrontWindow(app: app), elements: labels.enumerated().map {
        ScreenElement(id: ElementID($0.offset + 1), role: .button, label: $0.element)
    })
}

final class StandIn: InstantCommandMatching, LabelFinding, SafetyChecking, MacControlling, UserInteracting, Sendable {
    struct State {
        var screens: [ScreenSnapshot] = [screen("Start")]
        var frontApp: AppIdentity?
        var command: InstantCommand?
        var label = LabelMatch.none
        var decision = SafetyDecision.allow
        var failure: MacError?
        var unreadable: MacError?
        var says = true
        var answer: String?
        var reads = 0
        var performed: [Action] = []
        var questions: [String] = []
        var reviewed: [Action] = []
    }
    let state: Mutex<State>
    init(_ set: (inout State) -> Void = { _ in }) {
        var state = State()
        set(&state)
        self.state = Mutex(state)
    }
    subscript<T: Sendable>(_ path: KeyPath<State, T> & Sendable) -> T { state.withLock { $0[keyPath: path] } }

    func match(_ request: String) -> InstantCommand? { self[\.command] }
    func find(_ name: String, in screen: ScreenSnapshot) -> LabelMatch { self[\.label] }
    func mayRead(_ window: FrontWindow) -> SafetyDecision { window.app == vault ? .block("Vault is private") : .allow }
    func review(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) -> SafetyDecision {
        state.withLock { $0.reviewed.append(action); return $0.decision }
    }
    func frontWindow() async throws -> FrontWindow {
        state.withLock { FrontWindow(app: $0.frontApp ?? $0.screens[0].window.app) }
    }
    func readScreen() async throws -> ScreenSnapshot {
        try state.withLock { if let problem = $0.unreadable { throw problem }; $0.reads += 1; return $0.screens.count > 1 ? $0.screens.removeFirst() : $0.screens[0] }
    }
    func perform(_ action: Action, window: FrontWindow?, screen: ScreenSnapshot?) async throws -> String {
        try state.withLock {
            $0.performed.append(action)
            if let failure = $0.failure { $0.failure = nil; throw failure }
        }
        return "Did it"
    }
    func confirm(_ question: Core.Confirmation) async -> Bool { state.withLock { $0.questions.append(question.title); return $0.says } }
    func ask(_ question: String) async -> String? { state.withLock { $0.questions.append(question); return $0.answer } }
}

final class ScriptedModel: ActionModel, Sendable {
    let name: String
    let sendsDataOffMac: Bool
    private let replies: Mutex<[Result<Action, ModelError>]>
    let requests = Mutex<[ModelRequest]>([])
    init(name: String = "Local", leavesMac: Bool = false, _ replies: Result<Action, ModelError>...) {
        self.name = name
        sendsDataOffMac = leavesMac
        self.replies = Mutex(replies)
    }
    var seen: [ModelRequest] { requests.withLock { $0 } }
    func nextAction(for request: ModelRequest) async throws -> ModelReply {
        requests.withLock { $0.append(request) }
        let reply = replies.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
        return ModelReply(action: try reply.get(), usage: ModelUsage(inputTokens: 10, outputTokens: 1))
    }
}

func runner(_ parts: StandIn, _ model: ScriptedModel, helper: ScriptedModel? = nil, steps: Int = 25) -> TaskRunner {
    var limits = TaskRunner.Limits()
    limits.steps = steps
    return TaskRunner(commands: parts, labels: parts, safety: parts, mac: parts, person: parts, model: model, helper: helper, limits: limits)
}

let unused = ScriptedModel(name: "Unused", .failure(.failed("The model should not have been asked.")))
let click = Action.click(ElementID(1))

// MARK: Instant commands

@Test func easyCommandsNeedNoModelAndNoScreen() async {
    let parts = StandIn { $0.command = .run(.scroll(.down, .page)) }
    let report = await runner(parts, unused).run("scroll down")
    #expect(report.outcome == .done("Did it"))
    #expect(parts[\.performed] == [.scroll(.down, .page)] && parts[\.reviewed] == parts[\.performed])
    #expect(parts[\.reads] == 0 && unused.seen.isEmpty)
    #expect(report.timeToFirstAction != nil)
}

@Test(arguments: [("return", 1), ("space", 1), ("delete", 1), ("cmd+v", 1), ("a", 1), ("cmd+t", 0), ("down", 0), ("cmd+c", 0)])
func keysThatDependOnTheCursorAreCheckedAgainstTheScreen(keys: String, reads: Int) async throws {
    let combo = try #require(KeyCombo(keys))
    let parts = StandIn { $0.command = .run(.press(combo)) }
    #expect(await runner(parts, unused).run("press it").outcome == .done(""))
    #expect(parts[\.reads] == reads)
}

@Test func clickByNameUsesTheModelOnlyWhenUnsure() async {
    let sure = StandIn { $0.command = .clickNamed("Start"); $0.label = .one(ElementID(1)) }
    #expect(await runner(sure, unused).run("click start").outcome == .done("Did it"))
    #expect(sure[\.performed] == [click])

    let unsure = StandIn { $0.command = .clickNamed("Start"); $0.label = .several([ElementID(1), ElementID(2)]) }
    let model = ScriptedModel(.success(.finish("ok")))
    #expect(await runner(unsure, model).run("click start").outcome == .done("ok"))
    #expect(unsure[\.reads] == 1)
}

@Test func anAppThatIsNotFoundGoesToTheModel() async {
    let parts = StandIn { $0.command = .run(.openApp("Instagram")); $0.failure = .appNotFound("Instagram") }
    let model = ScriptedModel(.success(.finish("ok")))
    _ = await runner(parts, model).run("open Instagram")
    #expect(model.seen.first?.steps.first?.result == .failed(MacError.appNotFound("Instagram").localizedDescription))
}

// MARK: The model loop

@Test func doesNotAskAgainAfterThePersonSaidAccept() async {
    let page = ScreenSnapshot(window: screen("A").window, elements: [ScreenElement(id: ElementID(1), role: .button, label: "Accept"), ScreenElement(id: ElementID(2), role: .button, label: "Ignore")])
    func asked(_ request: String, for verb: String) async -> Int {
        let parts = StandIn { $0.screens = [page, screen("B")]; $0.decision = .ask(Confirmation(title: "Click “Accept”?", detail: "", confirmLabel: verb)) }
        return await runner(parts, ScriptedModel(.success(.click(ElementID(1))), .success(.finish("Accepted it")))).run(request).confirmationsAsked
    }
    #expect(await asked("Accept the invitation", for: "Accept") == 0)
    #expect(await asked("Sort out my invitations", for: "Accept") == 1)
    #expect(await asked("Accept the invitation", for: "Pay") == 1)
}

@Test func neverPressesTheOppositeWithoutAsking() async {
    // The second try presses the right one, so nobody is asked.
    let twoButtons = ScreenSnapshot(window: screen("A").window, elements: [ScreenElement(id: ElementID(1), role: .button, label: "Ignore"), ScreenElement(id: ElementID(2), role: .button, label: "Accept")])
    let parts = StandIn { $0.screens = [twoButtons, screen("B")] }
    let model = ScriptedModel(.success(.click(ElementID(1))), .success(.click(ElementID(2))), .success(.finish("Accepted it")))
    let report = await runner(parts, model).run("Accept the invitation")
    #expect(report.steps.map(\.summary) == ["Click “Accept”"] && report.confirmationsAsked == 0)
    #expect(model.seen[1].correction?.contains("opposite") == true)

    // It insists, and the person says no.
    let stubborn = StandIn { $0.screens = [twoButtons]; $0.says = false }
    let again = await runner(stubborn, ScriptedModel(.success(.click(ElementID(1))), .success(.click(ElementID(1))))).run("Accept the invitation")
    #expect(again.outcome == .stopped && again.steps.isEmpty && again.confirmationsAsked == 1)
}

@Test func worksThroughSeveralSteps() async {
    let parts = StandIn { $0.screens = [screen("A"), screen("B"), screen("C")] }
    let model = ScriptedModel(.success(.openApp("Chrome")), .success(click), .success(.finish("All done")))
    let events = Mutex<[RunEvent]>([])
    let report = await runner(parts, model).run("do it") { event in events.withLock { $0.append(event) } }
    #expect(report.outcome == .done("All done"))
    #expect(report.steps.map(\.summary) == ["Open Chrome", "Click “B”"])
    #expect(report.usage == ModelUsage(inputTokens: 30, outputTokens: 3))
    #expect(events.withLock { $0.first } == .started("do it") && events.withLock { $0.last } == .finished(report))
}

@Test func aPageWithoutAnAddressIsLeftOut() async {
    let mac = StandIn { $0.unreadable = .addressHidden }
    let model = ScriptedModel(.success(.finish("ok")))
    #expect(await runner(mac, model).run("sum this up").outcome == .done("ok"))
    #expect(model.seen.map(\.screen) == [.hidden("the browser does not say which page this is, so it may be private")])
}

@Test func aMissingPermissionSaysWhereToTurnItOn() async {
    let mac = StandIn { $0.unreadable = .controlNotAllowed }
    let model = ScriptedModel(.success(.finish("ok")))
    let report = await runner(mac, model).run("sum this up")
    #expect(report.outcome == .done("ok") && report.lacksControl)
    guard case .hidden(let reason) = model.seen.first?.screen else { Issue.record("should be hidden"); return }
    #expect(reason.hasSuffix(MacError.controlSetting) && MacError.controlNotAllowed.localizedDescription.contains(MacError.controlSetting))
    #expect(await runner(StandIn(), ScriptedModel(.success(.finish("ok")))).run("sum this up").lacksControl == false)
}

@Test func withoutTheScreenItSaysSoInsteadOfAsking() async {
    let hidden = RunOutcome.failed(MacError.controlNotAllowed.localizedDescription)
    // Even when the safety check would want a yes first.
    for reply: Result<Action, ModelError> in [.success(.askUser("What is the name of the cafe?")), .success(.press(KeyCombo("return")!)), .failure(.badReply("No."))] {
        let mac = StandIn { $0.unreadable = .controlNotAllowed; $0.answer = "Blue Door"; $0.decision = .ask(Core.Confirmation(title: "Sure?", detail: "", confirmLabel: "Yes")) }
        let report = await runner(mac, ScriptedModel(reply), helper: unused).run("when does it close")
        #expect(report.outcome == hidden && report.lacksControl)
        #expect(mac[\.questions].isEmpty && mac[\.performed].isEmpty)
    }
    let mac = StandIn { $0.unreadable = .controlNotAllowed }
    #expect(await runner(mac, ScriptedModel(.success(.openApp("Chrome")), .success(.finish("Open")))).run("open Chrome").outcome == .done("Open"))
    #expect(mac[\.performed] == [.openApp("Chrome")])
}

@Test func withoutTheScreenItOpensOnlyWhatWasNamed() async {
    let site = Action.openURL(URL(string: "https://www.instagram.com")!)
    let mac = StandIn { $0.unreadable = .controlNotAllowed }
    let named = await runner(mac, ScriptedModel(.success(.openApp("Chrome")), .success(site))).run("Open Chrome and go to Instagram")
    #expect(mac[\.performed] == [.openApp("Chrome"), site])
    #expect(named.outcome == .failed("Did it. " + MacError.controlNotAllowed.localizedDescription) && named.lacksControl)

    let other = StandIn { $0.unreadable = .controlNotAllowed }
    _ = await runner(other, ScriptedModel(.success(.openApp("System Settings")))).run("summarise this page")
    #expect(other[\.performed].isEmpty)
}

@Test func stopsGoingInCircles() async {
    // Two pages that lead to each other, again and again.
    let mac = StandIn { $0.screens = (0..<20).map { screen($0.isMultiple(of: 2) ? "A" : "B") } }
    let back = Action.openURL(URL(string: "https://example.com")!)
    let model = ScriptedModel(.success(click), .success(back), .success(click), .success(back), .success(click), .success(back))
    #expect(await runner(mac, model).run("x").outcome == .failed("I was going in circles, so I stopped."))
    #expect(mac[\.performed].count == 5 || mac[\.performed].count == 4)

    // The same steps on a list that gets shorter are fine.
    let list = StandIn { $0.screens = (0..<7).map { screen("\($0)") } }
    let clearing = ScriptedModel(.success(click), .success(back), .success(click), .success(back), .success(click), .success(back), .success(.finish("ok")))
    #expect(await runner(list, clearing).run("x").outcome == .done("ok"))
}

@Test func openingAKnownNameTriesTheAppAndThenTheWebsite() async {
    let site = URL(string: "https://www.youtube.com")!
    let without = StandIn { $0.command = .open(app: "YouTube", site: site); $0.failure = .appNotFound("YouTube") }
    #expect(await runner(without, unused).run("open YouTube").outcome == .done("Did it"))
    #expect(without[\.performed] == [.openApp("YouTube"), .openURL(site)])
    let with = StandIn { $0.command = .open(app: "YouTube", site: site) }
    #expect(await runner(with, unused).run("open YouTube").outcome == .done("Did it"))
    #expect(with[\.performed] == [.openApp("YouTube")])
}

@Test func neverAsksTheSameThingTwice() async {
    let person = StandIn { $0.answer = "The first one" }
    let model = ScriptedModel(.success(.askUser("Which one?")), .success(.askUser("which one")), .success(.askUser("What colour?")), .success(.finish("ok")))
    #expect(await runner(person, model).run("x").outcome == .done("ok"))
    #expect(person[\.questions] == ["Which one?", "What colour?"])
    #expect(model.seen.map { $0.correction == nil } == [true, true, false, true])

    let stubborn = StandIn { $0.answer = "The first one" }
    guard case .failed = await runner(stubborn, ScriptedModel(.success(.askUser("Which one?")))).run("x").outcome else { Issue.record("should give up"); return }
    #expect(stubborn[\.questions].count == 1)
}

@Test func aBadReplyIsExplainedThenGivenUpOn() async {
    let once = ScriptedModel(.failure(.badReply("No element 9.")), .success(.finish("ok")))
    #expect(await runner(StandIn(), once).run("x").outcome == .done("ok"))
    #expect(once.seen.map(\.correction) == [nil, "No element 9."])

    let costly = ScriptedModel(.failure(.badReply("No.", usage: ModelUsage(charactersSentOffMac: 700))), .success(.finish("ok")))
    #expect(await runner(StandIn(), costly).run("x").usage.charactersSentOffMac == 700)

    let always = ScriptedModel(.failure(.badReply("No.")))
    guard case .failed = await runner(StandIn(), always).run("x").outcome else { Issue.record("should fail"); return }
    #expect(always.seen.count == 3)
}

@Test func anActionThatChangesNothingIsReportedToTheModel() async {
    let model = ScriptedModel(.success(click))
    let report = await runner(StandIn(), model).run("x")
    #expect(model.seen[0].steps.isEmpty && model.seen[1].steps[0].result != .worked("Did it"))
    #expect(report.steps.count == 3)
    guard case .failed = report.outcome else { Issue.record("should give up"); return }
}

@Test func stopsAtTheStepLimit() async {
    let parts = StandIn { $0.screens = (1...20).map { screen("\($0)") } }
    #expect(await runner(parts, ScriptedModel(.success(click)), steps: 5).run("x").steps.count == 5)
}

// MARK: Safety

@Test func blockedActionsNeverRun() async {
    let parts = StandIn { $0.decision = .block("No") }
    #expect(await runner(parts, ScriptedModel(.success(click))).run("x").outcome == .blocked("No"))
    #expect(parts[\.performed].isEmpty)
}

@Test func sayingNoEndsTheTask() async {
    let parts = StandIn { $0.decision = .ask(Core.Confirmation(title: "Send?", detail: "", confirmLabel: "Send")); $0.says = false }
    let report = await runner(parts, ScriptedModel(.success(click))).run("x")
    #expect(report.outcome == .stopped && report.confirmationsAsked == 1)
    #expect(parts[\.performed].isEmpty)
}

@Test func privateWindowsAreNeverRead() async {
    let parts = StandIn { $0.screens = [screen("Secret", app: vault)] }
    let model = ScriptedModel(.success(.finish("ok")))
    _ = await runner(parts, model).run("x")
    #expect(parts[\.reads] == 0)
    #expect(model.seen.first?.screen == .hidden("Vault is private"))
}

@Test func aWindowThatTurnsPrivateWhileReadingIsDropped() async {
    let parts = StandIn { $0.screens = [screen("Secret", app: vault)]; $0.frontApp = chrome }
    let model = ScriptedModel(.success(.finish("ok")))
    _ = await runner(parts, model).run("x")
    #expect(model.seen.first?.screen == .hidden("Vault is private"))
}

@Test func stoppingPreventsTheNextAction() async {
    struct SlowModel: ActionModel {
        let name = "Slow", sendsDataOffMac = false
        // Ignores cancellation on purpose: the loop must still stop.
        func nextAction(for request: ModelRequest) async throws -> ModelReply {
            try? await Task.sleep(for: .milliseconds(80))
            return ModelReply(action: click)
        }
    }
    let parts = StandIn()
    let task = Task { await TaskRunner(commands: parts, labels: parts, safety: parts, mac: parts, person: parts, model: SlowModel()).run("x") }
    try? await Task.sleep(for: .milliseconds(20))
    task.cancel()
    #expect(await task.value.outcome == .stopped)
    #expect(parts[\.performed].isEmpty)
}

// MARK: Hybrid

@Test func claudeHelpsOnlyAfterAYes() async {
    let stuck = ScriptedModel(name: "Local", .failure(.badReply("No.")))
    let claude = ScriptedModel(name: "Claude", leavesMac: true, .success(.finish("Claude did it")))
    let yes = StandIn()
    #expect(await runner(yes, stuck, helper: claude).run("x").outcome == .done("Claude did it"))
    #expect(yes[\.questions] == ["Ask Claude for help?"])

    let unasked = ScriptedModel(name: "Claude", leavesMac: true, .success(.finish("no")))
    let no = StandIn { $0.says = false }
    guard case .failed = await runner(no, ScriptedModel(name: "Local", .failure(.badReply("No."))), helper: unasked).run("x").outcome
    else { Issue.record("should give up"); return }
    #expect(unasked.seen.isEmpty)
}
