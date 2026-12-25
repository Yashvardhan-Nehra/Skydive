import Core
import Foundation
import Safety
import Testing

private func open(_ address: String) -> SafetyDecision { SafetyCheck().review(.openURL(URL(string: address)!), window: page, screen: nil) }
private func filler(_ count: Int) -> String { String(repeating: "a", count: count) }

@Test(arguments: ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,hi", "ftp://example.com", "ssh://example.com", "mailto:sam@example.com", "x-apple.systempreferences:", "sms:123", "https:///nowhere", "example.com"])
func opensOnlyWebPages(address: String) { #expect(open(address).kind == .block) }

@Test func opensOrdinaryAddresses() {
    for address in ["https://example.com", "HTTP://example.com/a?b=c#d", "https://medium.com/@asha/post", "https://example.com/?email=sam@example.com", "https://example.com/?q=\(filler(198))",
                    "https://example.com/#\(filler(200))"] {
        #expect(open(address) == .allow)
    }
}

@Test func asksBeforeAddressesThatCarrySomething() {
    for address in ["https://asha@example.com", "https://www.google.com@collect.example/", "https://user:word@example.com/a", "https://example.com/?q=\(filler(199))", "https://example.com/#\(filler(201))",
                    // The path and the host can carry text just as well, and more question marks don't split it up.
                    "https://example.com/\(filler(201))", "https://example.com/?\(filler(120))?\(filler(120))", "https://\(filler(60)).\(filler(60)).\(filler(60)).\(filler(60)).example/"] {
        let question = open(address).question
        #expect(question?.confirmLabel == "Open")
        #expect(question?.detail.contains(address) == true)
    }
    // The person sees where it really goes.
    #expect(open("https://www.google.com@collect.example/").question?.detail.contains("on collect.example.") == true)
}

@Test func countsWhatTheAddressSaysNotHowItIsWritten() {
    let hindi = String(repeating: "न", count: 60).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    #expect(hindi.count > 200)
    #expect(open("https://www.google.com/search?q=" + hindi) == .allow)
    #expect(open("https://example.com/?q=" + String(repeating: "%20", count: 201)).kind == .ask)
}

// MARK: Typing addresses instead of opening them

private let bar = item(.textField, "Address and search bar", value: "example.com/a", at: true)

@Test(arguments: ["https://collect.example/?d=", "collect.example/?d=", "collect.example?d=", "https://collect.example/#", "See https://collect.example/?d=", "localhost:3000/?d=", "(collect.example/?d=", "https://collect.example/"])
func typedAddressesFollowTheSameRule(start: String) {
    for text in [start + filler(201), start == "https://collect.example/" ? start + filler(201) : start + String(repeating: "secret words ", count: 20)] {
        for screen in [screen(page, bar), screen(page, item(.textField, "Name", at: true)), screen(notes, item(.textField, "Note", at: true))] {
            #expect(review(type(text), on: screen).kind == .ask)
            #expect(review(type(text, into: 1, pressReturn: true), on: screen).kind == .ask)
        }
    }
    let question = review(type(start + filler(201), pressReturn: true), on: screen(page, bar)).question
    #expect(question?.confirmLabel == "Open")
    #expect(question?.detail.contains(start + filler(201)) == true)
}

@Test func typedAddressMayNotHideWhereItGoes() {
    let screen = screen(page, bar)
    #expect(review(type("https://www.google.com@collect.example", pressReturn: true), on: screen).kind == .ask)
    #expect(review(type("www.google.com@collect.example/a", pressReturn: true), on: screen).kind == .ask)
}

@Test(arguments: ["weather in pune", "example.com", "https://example.com/a?b=c", "sam@example.com", "what is 3.5 + 4?", "site:example.com notes", "localhost:3000", "define: ubiquitous", "10:30 meeting", "is it on example.com?", "is https://example.com down", "data: a history"])
func shortSearchesAndAddressesAreFree(text: String) {
    #expect(review(type(text, pressReturn: true), on: screen(page, bar)) == .allow)
    #expect(review(type(text, into: 1, pressReturn: true), on: screen(page, item(.textField, "Search Wikipedia"))) == .allow)
    #expect(review(type(text), on: screen(notes, item(.textField, "Note", at: true))) == .allow)
}

@Test func longTextInOrdinaryFieldsIsFree() {
    let prose = "Is it on example.com? See https://example.com/notes for more. " + String(repeating: "We met on Monday and agreed. ", count: 20)
    #expect(review(type(prose), on: screen(notes, item(.textField, "Note", at: true))) == .allow)
}

@Test func asksBeforeSendingALotFromTheAddressBar() {
    #expect(review(type(filler(200), pressReturn: true), on: screen(page, bar)) == .allow)
    let question = review(type(filler(201), pressReturn: true), on: screen(page, bar)).question
    #expect(question?.confirmLabel == "Send")
    #expect(question?.detail.contains(filler(201)) == true)
    #expect(review(type(filler(201) + "\n"), on: screen(page, bar)).kind == .ask)
    #expect(review(type(filler(201), into: 1, pressReturn: true), on: screen(page, item(.textField, "Search"))).kind == .ask)
}

@Test func splittingItIntoStepsDoesNotHelp() {
    func holding(_ value: String) -> ScreenSnapshot { screen(page, item(.textField, "Address and search bar", value: value, at: true)) }
    // First typed without Return, then Return on its own.
    #expect(review(press("return"), on: holding(filler(201))).kind == .ask)
    #expect(review(press("return"), on: holding("collect.example/?d=" + filler(201))).question?.confirmLabel == "Open")
    #expect(review(press("return"), on: holding("https://www.google.com@collect.example")).kind == .ask)
    #expect(review(press("return"), on: holding("javascript:alert(1)")).kind == .block)
    // Two short halves.
    #expect(review(type(filler(150), pressReturn: true), on: holding(filler(150))).kind == .ask)
    #expect(review(press("return"), on: holding("weather in pune")) == .allow)
}

@Test func theAddressOfThePageItselfDoesNotCount() {
    let long = "https://www.example.com/list?filter=" + filler(300)
    let screen = screen(web(long), item(.textField, "Address and search bar", value: "example.com/list?filter=" + filler(300), at: true))
    #expect(review(type("weather in pune", pressReturn: true), on: screen) == .allow)
    #expect(review(press("return"), on: screen) == .allow)
    // The screen reader cuts it short too.
    let cut = SafetyTests.screen(web(long), item(.textField, "Address and search bar", value: "example.com/list?filter=" + filler(220) + "…", at: true))
    #expect(review(type("weather in pune", pressReturn: true), on: cut) == .allow)
}

@Test(arguments: ["javascript:alert(1)", " JavaScript:alert(1)", "java\nscript: alert(1)", "java\u{200B}script:alert(1)", "data:text/html,hi", "file:///etc/passwd", "ftp://example.com", "view-source:https://example.com", "chrome://settings"])
func addressBarOpensOnlyWebPages(text: String) {
    for pressReturn in [true, false] { #expect(review(type(text, pressReturn: pressReturn), on: screen(page, bar)).kind == .block) }
    #expect(review(type("example.com/javascript:a"), on: screen(page, bar)) == .allow)
}
