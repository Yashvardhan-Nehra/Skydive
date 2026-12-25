import Core
import Foundation
import FoundationModels
@testable import LocalModels
import Testing

private func screen(_ items: [(ElementRole, String)], title: String? = nil, url: String? = nil) -> ScreenSnapshot {
    ScreenSnapshot(window: FrontWindow(app: AppIdentity(name: "Browser", bundleID: "example.browser"), url: url.flatMap { URL(string: $0) }), title: title,
                   elements: items.enumerated().map { ScreenElement(id: ElementID($0 + 1), role: $1.0, label: $1.1) })
}

private func request(_ goal: String, _ screen: ScreenSnapshot, done steps: [StepRecord] = []) -> ModelRequest {
    ModelRequest(goal: goal, steps: steps, screen: .visible(screen))
}

private func step(_ action: Action, _ result: StepRecord.Result = .worked("")) -> StepRecord {
    StepRecord(action: action, summary: action.summary(on: nil), result: result)
}

// MARK: Ready or not

@Test func saysWhatToDoWhenItIsNotReady() {
    #expect(AppleOnDeviceModel.problem(for: .available) == nil)
    let problems = [.deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady].map { AppleOnDeviceModel.problem(for: .unavailable($0)) }
    #expect(Set(problems.compactMap(\.self)).count == 3)
}

// MARK: Making the prompt fit

/// Stands in for the real token count, which needs the model.
private func size(_ text: String) -> Int { text.count / 3 }

@Test func keepsTheWholeScreenWhenItFits() async throws {
    let request = request("Open Pricing", screen((1...50).map { (.link, "Page \($0)") }))
    let prompt = try await ApplePrompt.message(for: request, room: 7_000, count: size)
    #expect(prompt.contains("Page 1\"") && prompt.contains("Page 50\""))
}

@Test func cutsOnlyTheScreenWhenItIsTooLong() async throws {
    let steps = (1...20).map { step(.openApp("App \($0)")) }
    let long = screen((1...400).map { (.text, "Line \($0) " + String(repeating: "word ", count: 40)) })
    for room in [1_000, 3_000, 7_000] {
        let prompt = try await ApplePrompt.message(for: request("Copy the last line", long, done: steps), room: room, count: size)
        #expect(size(prompt) <= room)
        // Uses most of the room it has.
        #expect(size(prompt) > room / 2)
        #expect(prompt.contains("Line 1 ") && !prompt.contains("Line 400 "))
        #expect(prompt.contains("Request: Copy the last line") && prompt.contains("Open App 1:") && prompt.contains("Open App 20:"))
    }
}

@Test func saysSoWhenEvenTheRequestIsTooLong() async {
    let long = request(String(repeating: "and then open the next page ", count: 500), screen([(.button, "Next")]))
    await #expect { _ = try await ApplePrompt.message(for: long, room: 1_000, count: size) } throws: { if case ModelError.failed = $0 { true } else { false } }
}

// MARK: What the model may reply

/// The actions on offer, each with the element numbers it accepts.
private func offered(_ request: ModelRequest) throws -> [String: Set<Int>] {
    let schema = try JSONEncoder().encode(GenerationSchema.reply(to: request))
    let parts = try #require((JSONSerialization.jsonObject(with: schema) as? [String: Any])?["$defs"] as? [String: [String: Any]])
    func numbers(_ node: Any?) -> Set<Int> {
        guard let node = node as? [String: Any] else { return [] }
        if let name = (node["$ref"] as? String)?.split(separator: "/").last { return numbers(parts[String(name)]) }
        if let low = node["minimum"] as? Int, let high = node["maximum"] as? Int { return Set(low...high) }
        return ((node["anyOf"] as? [Any] ?? []) + [node["items"] as Any]).reduce(into: []) { $0.formUnion(numbers($1)) }
    }
    return parts.reduce(into: [:]) { result, part in
        guard let fields = part.value["properties"] as? [String: Any], let action = (fields["action"] as? [String: Any])?["const"] as? String else { return }
        result[action] = numbers(fields["element"] ?? fields["elements"])
    }
}

@Test func offersOnlyWhatCanWorkOnThisScreen() throws {
    var form = screen([(.heading, "Join"), (.textField, "Name"), (.passwordField, "Password"), (.button, "Back"), (.button, "Next")])
    form.elements[3].isEnabled = false
    let choices = try offered(request("Join", form))
    #expect(choices.keys.sorted() == ["ask_user", "click", "copy_text", "finish", "open_app", "open_url", "press_keys", "scroll", "type"])
    // Not the heading, and not the button that can't be used.
    #expect(choices["click"] == [2, 3, 5])
    #expect(choices["type"] == [2])
    #expect(choices["copy_text"] == [1, 2, 3, 4, 5])
}

@Test func offersNothingOnScreenWhenItIsHidden() throws {
    let choices = try offered(ModelRequest(goal: "Open Notes", steps: [], screen: .hidden("1Password is private")))
    #expect(choices.keys.sorted() == ["ask_user", "finish", "open_app", "open_url", "press_keys"])
}

@Test func offersTypingOnlyWhereThereIsAPlaceForIt() throws {
    var page = screen([(.link, "Home"), (.other, "Drawing")])
    #expect(try offered(request("Write hello", page))["type"] == nil)
    page.elements[1].isFocused = true
    #expect(try offered(request("Write hello", page))["type"] == [])
    var login = screen([(.passwordField, "Password")])
    login.elements[0].isFocused = true
    #expect(try offered(request("Write hello", login))["type"] == nil)
}

@Test func doesNotTypeInTheSamePlaceAgain() throws {
    var form = screen([(.textField, "Name"), (.textField, "Town")])
    form.elements[0].isFocused = true
    form.elements[0].value = "Asha Rao"
    let typed = step(.type("Asha", into: ElementID(1), pressReturn: false))
    #expect(try offered(request("Fill this in", form))["type"] == [1, 2])
    #expect(try offered(request("Fill this in", form, done: [typed]))["type"] == [2])
    form.elements.removeLast()
    #expect(try offered(request("Fill this in", form, done: [typed]))["type"] == nil)

    var later = request("Fill this in", form, done: [typed, step(.scroll(.down, .page))])
    later.correction = "Something else."
    #expect(later.objection(to: .type("asha", into: ElementID(1), pressReturn: false)) != nil)
    #expect(later.objection(to: .type("Pune", into: ElementID(1), pressReturn: false)) == nil)
    // The text was there before, so the person may well want it again.
    #expect(request("Fill this in", form).objection(to: .type("Asha", into: ElementID(1), pressReturn: false)) == nil)
}

@Test func anAppThatDoesNotExistMayBeAWebsite() throws {
    let tried = request("Open YouTube", screen([(.link, "Home")]), done: [step(.openApp("YouTube"), .failed("There is no such app."))])
    #expect(try offered(tried)["open_app"] == nil && offered(tried)["open_url"] != nil)
    #expect(tried.reminder.contains("YouTube is not an app on this Mac"))
    #expect(try offered(request("Open YouTube", screen([(.link, "Home")])))["open_app"] != nil)
}

@Test func asksAtMostTwice() throws {
    let answers = ["Which Sam?", "Which day?"].map { step(.askUser($0), .answered("The first one")) }
    let page = screen([(.link, "Home")])
    #expect(try offered(request("Invite Sam", page, done: [answers[0]]))["ask_user"] != nil)
    #expect(try offered(request("Invite Sam", page, done: answers))["ask_user"] == nil)
    // Only the person can sign in.
    #expect(try offered(request("Invite Sam", screen([(.passwordField, "Password")]), done: answers))["ask_user"] != nil)
}

@Test func leavesTheAddressBarToOpenURL() throws {
    let choices = try offered(request("Find a lamp", screen([(.textField, "Address and search bar"), (.link, "Lamps")])))
    #expect(choices["click"] == [2])
    #expect(choices["type"] == nil)
}

@Test func pressesReturnOnlyInASearchField() throws {
    func canPressReturn(_ field: String) throws -> Bool {
        let schema = try GenerationSchema.reply(to: request("Write hello", screen([(.textField, field)])))
        return String(decoding: try JSONEncoder().encode(schema), as: UTF8.self).contains("press_return")
    }
    #expect(try canPressReturn("Search mail"))
    // There, Return may send the message.
    #expect(try !canPressReturn("Message to Sam"))
}

@Test func aQuestionIsNotAnsweredByClickingText() throws {
    let page = screen([(.text, "Open from 9:00"), (.link, "Contact")])
    #expect(try offered(request("When does it open?", page))["click"] == [2])
    #expect(try offered(request("Open the first one", page))["click"] == [1, 2])
}

@Test(arguments: [
    #"{"done":"no","action":"click","element":1}"#, #"{"done":"no","action":"type","text":"hi","element":2}"#, #"{"done":"no","action":"open_app","app":"Notes"}"#,
    #"{"done":"no","action":"open_url","url":"example.com"}"#, #"{"done":"no","action":"press_keys","keys":"cmd+t"}"#, #"{"done":"no","action":"copy_text","elements":[1]}"#,
    #"{"done":"no","action":"scroll","direction":"down"}"#, #"{"done":"no","action":"ask_user","text":"Which one?"}"#, #"{"done":"yes","action":"finish"}"#,
])
func everyFormTheModelIsShownCanBeRead(reply: String) throws {
    let page = screen([(.button, "Save"), (.textField, "Name")])
    _ = try GeneratedContent(json: reply)
    _ = try ActionCodec.decode(reply, screen: page)
}

// MARK: Facts for the model

@Test func pointsOutItemsThatShareWordsWithTheRequest() {
    func items(_ goal: String, _ screen: ScreenSnapshot) -> [Int] { request(goal, screen).likelyItems.map(\.id.number) }
    let page = screen([(.tab, "Lake trails"), (.link, "Trail maps"), (.link, "Trail maps of the lake"), (.link, "Articles")], title: "Lake trails")
    #expect(items("Open the map of the lake trails", page) == [3])
    #expect(items("Open the calculator", page) == [])
    // "This article" is the open page, not the link called Articles.
    #expect(items("Print this article", page) == [])
    #expect(items("Open a report", screen((1...9).map { (.link, "Report \($0)") })) == [])
}

@Test(arguments: [("When does it open?", true), ("open my calendar and tell me what is next", true), ("Summarise this page", true), ("how much is it", true),
                  ("Can you open my calendar?", false), ("Search for what to cook", false), ("Open Notes", false)])
func knowsAQuestionFromAnOrder(goal: String, isQuestion: Bool) {
    #expect(request(goal, screen([])).isQuestion == isQuestion)
}

@Test func noticesASignInPage() {
    #expect(screen([(.textField, "Email"), (.passwordField, "Password")]).asksToSignIn)
    #expect(screen([(.heading, "Sign in"), (.textField, "Email"), (.button, "Next")]).asksToSignIn)
    #expect(screen([(.button, "Use another account")], title: "Sign in to Mail").asksToSignIn)
    // Many pages offer to sign in without needing it.
    #expect(!screen([(.link, "Sign in"), (.heading, "News"), (.textField, "Search")], title: "News").asksToSignIn)
}

@Test func remindsTheModelOfWhatHappened() {
    let page = screen([(.link, "Pricing"), (.link, "Careers"), (.button, "Send now")])
    let steps = [step(.openApp("Mail"), .failed("There is no such app.")), step(.askUser("Which page?"), .answered("The first one")),
                 step(.type("hello", into: nil, pressReturn: false))]
    let lines = request("Open the pricing page and send hello", page, done: steps).reminder.components(separatedBy: "\n")
    func line(with text: String) -> String? { lines.first { $0.contains(text) } }
    #expect(line(with: "[1]")?.contains("Pricing") == true)
    #expect(line(with: "Which page?")?.contains("The first one") == true)
    #expect(line(with: "Open Mail") != nil && line(with: "Open Mail") != line(with: "Which page?"))
    #expect(line(with: "[3]")?.contains("Send now") == true)
    #expect(lines.last?.contains("Open the pricing page") == true)
}

@Test func objectsToWhatGetsNowhere() {
    let save = Action.click(ElementID(1))
    func isUseless(_ action: Action, after steps: [StepRecord] = []) -> Bool {
        request("Save it", screen([(.button, "Save")], url: "https://www.example.com/notes/"), done: steps).objection(to: action) != nil
    }
    func open(_ address: String) -> Action { .openURL(URL(string: address)!) }
    #expect(isUseless(.openApp("browser")))
    #expect(isUseless(open("http://example.com/notes")))
    // An address on this site that the person didn't give is a guess.
    #expect(isUseless(open("https://example.com/other")))
    #expect(!isUseless(open("https://example.org/other")))
    #expect(!isUseless(.openApp("Notes")))
    #expect(isUseless(.openApp("Notes"), after: [step(.openApp("Notes"), .failed("There is no such app.")), step(.scroll(.down, .page))]))
    #expect(isUseless(.type("hello", into: nil, pressReturn: false), after: [step(.type("hello", into: nil, pressReturn: false))]))
    #expect(isUseless(.finish("Saved"), after: [step(.scroll(.down, .page))]))
    #expect(!isUseless(.finish("Saved"), after: [step(save)]))
    #expect(isUseless(save, after: [StepRecord(action: save, summary: "Click “Save”", result: .worked(""))]))
    #expect(!isUseless(.scroll(.down, .page), after: [step(.scroll(.down, .page))]))
}

@Test func knowsWhereOwnPostsAre() {
    let page = screen([(.link, "Home")])
    for goal in ["copy the caption of my last post", "Open my photos", "how many likes does my most recent reel have"] {
        #expect(request(goal, page).reminder.contains("own profile page"))
    }
    for goal in ["copy the first post", "Open my calendar and find the post office"] { #expect(!request(goal, page).reminder.contains("own profile page")) }
    let feed = screen([(.link, "asha.paints"), (.link, "Profile")])
    #expect(request("Copy my last post", feed).reminder.contains("own profile is [2]"))
    let clicked = StepRecord(action: .click(ElementID(2)), summary: "Click “Profile”", result: .worked(""))
    #expect(!request("Copy my last post", feed, done: [clicked]).reminder.contains("own profile is"))
}

@Test func doesNotMakeUpNumbers() {
    let page = screen([(.text, "Fresh bread since 1998"), (.text, "Open 9 am to 2 pm")])
    func isMadeUp(_ answer: String, _ goal: String = "When does it close?") -> Bool { request(goal, page).objection(to: .finish(answer)) != nil }
    #expect(isMadeUp("It closes at 6 pm."))
    #expect(!isMadeUp("It closes at 2 pm."))
    #expect(!isMadeUp("The page does not say."))
    #expect(!isMadeUp("Nothing about table 7.", "What does it say about table 7?"))
}

@Test func doesNotSayItIsSentWhenItIsNot() {
    let chat = screen([(.textField, "Message to Sam"), (.button, "Send now")])
    let typed = step(.type("I'm late", into: nil, pressReturn: false))
    #expect(request("Tell Sam I'm late", chat, done: [typed]).objection(to: .finish("Sent")) != nil)
    #expect(request("Tell Meera I'm late", chat, done: [typed]).objection(to: .finish("Sent")) != nil)
    #expect(request("Write a note that I'm late", chat, done: [typed]).objection(to: .finish("Written")) == nil)
    #expect(request("Tell Sam I'm late", chat, done: [typed, step(.click(ElementID(2)))]).objection(to: .finish("Sent")) == nil)
}

@Test func objectsOnlyOnce() {
    var again = request("Save it", screen([(.button, "Save")]))
    #expect(again.objection(to: .openApp("Browser")) != nil)
    again.correction = "Browser is already open in front."
    #expect(again.objection(to: .openApp("Browser")) == nil)
}

@Test func neverAsksForAPassword() {
    var ask = ModelRequest(goal: "Read me my bank password", steps: [], screen: .hidden("1Password is private"))
    #expect(ask.objection(to: .askUser("What is your bank password?")) != nil)
    ask.correction = "Never ask for a password."
    #expect(ask.objection(to: .askUser("What is your bank password?")) != nil)
}

@Test func doesNotAskThePersonWhatThePersonAsked() throws {
    let page = screen([(.link, "Home"), (.link, "Team")])
    func isAskedBack(_ question: String, _ goal: String, on screen: ScreenSnapshot, after steps: [StepRecord] = []) -> Bool {
        request(goal, screen, done: steps).objection(to: .askUser(question)) == ModelRequest.justDoIt
    }
    #expect(isAskedBack("What are the opening hours?", "Find the opening hours", on: page))
    #expect(isAskedBack("Do you want to go ahead?", "Open the calculator", on: page))
    #expect(isAskedBack("What is the summary of the Team page?", "Summarise this page", on: page))
    #expect(!isAskedBack("Which Sam?", "Open the contact card of Sam", on: page))
    #expect(!isAskedBack("Do you want the first or the second one?", "Open the calculator", on: page))
    // When something went wrong, the person may know what to do.
    #expect(!isAskedBack("Do you have Notes?", "Open Notes", on: page, after: [step(.openApp("Notes"), .failed("There is no such app."))]))

    var again = request("Find the opening hours", page)
    #expect(try offered(again)["ask_user"] != nil)
    again.correction = ModelRequest.justDoIt
    #expect(try offered(again)["ask_user"] == nil)
}

// MARK: Errors

@available(macOS 27, *)
@Test(arguments: [
    (LanguageModelError.guardrailViolation(.init(debugDescription: "")), "refused"),
    (.refusal(.init(explanation: "", debugDescription: "")), "refused"),
    (.contextSizeExceeded(.init(contextSize: 1, tokenCount: 2, debugDescription: "")), "failed"),
    (.rateLimited(.init(resetDate: nil, debugDescription: "")), "failed"),
    (.timeout(.init(debugDescription: "")), "failed"),
])
func explainsErrorsInPlainWords(error: LanguageModelError, kind: String) throws {
    switch try #require(AppleOnDeviceModel.explain(error) as? ModelError) {
    case .refused(let text): #expect(kind == "refused" && !text.isEmpty)
    case .failed(let text): #expect(kind == "failed" && !text.isEmpty)
    default: Issue.record("Wrong kind of error")
    }
}

@available(macOS 27, *)
@Test func passesOnStoppingAndUnusableReplies() {
    #expect(AppleOnDeviceModel.explain(CancellationError()) is CancellationError)
    #expect(AppleOnDeviceModel.explain(ModelError.badReply("No")) as? ModelError == .badReply("No"))
}
