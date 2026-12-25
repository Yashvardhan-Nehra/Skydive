import Commands
import Core
import Foundation
import Testing

private func match(_ request: String) -> InstantCommand? { InstantCommands().match(request) }
private func keys(_ text: String) -> InstantCommand { .run(.press(KeyCombo(text)!)) }
private func web(_ text: String) -> InstantCommand { .run(.openURL(URL(string: text)!)) }

@Test(arguments: [
    ("Scroll down.", ScrollDirection.down, ScrollAmount.page), ("scroll up", .up, .page), ("Scroll left", .left, .page), ("scroll to the right", .right, .page),
    ("Scroll down a little.", .down, .little), ("scroll down a bit", .down, .little), ("Scroll up just a little bit, please.", .up, .little), ("scroll a bit down", .down, .little),
    ("Scroll to the top.", .up, .end), ("scroll to the bottom of the page", .down, .end), ("Scroll all the way down", .down, .end), ("scroll down all the way", .down, .end),
    ("scroll all the way to the top", .up, .end), ("scroll all the way to the right", .right, .end), ("go to the top", .up, .end), ("Go to the bottom of this page.", .down, .end),
    ("Page down", .down, .page), ("page up", .up, .page), ("scroll down one page", .down, .page), ("Scroll the page up", .up, .page), ("scroll down more", .down, .page), ("scroll back up", .up, .page),
    ("Hey, um, can you please scroll down for me?", .down, .page), ("Now scroll down now", .down, .page), ("scroll down right now", .down, .page),
])
func scrolls(request: String, direction: ScrollDirection, amount: ScrollAmount) {
    #expect(match(request) == .run(.scroll(direction, amount)))
}

@Test(arguments: [
    ("Open Chrome.", "Chrome"), ("open Google Chrome", "Google Chrome"), ("Launch Slack", "Slack"), ("Start the Calculator app", "Calculator"),
    ("Could you open up Visual Studio Code, please?", "Visual Studio Code"), ("open Messages", "Messages"), ("Open System Settings for me", "System Settings"),
])
func opensApps(request: String, app: String) { #expect(match(request) == .run(.openApp(app))) }

@Test(arguments: [
    ("Open instagram.com.", "https://instagram.com"), ("Go to instagram dot com", "https://instagram.com"), ("open Docs dot Google dot com", "https://docs.google.com"),
    ("visit www.bbc.co.uk", "https://www.bbc.co.uk"), ("go to github dot com slash apple", "https://github.com/apple"), ("Open parcels.example/track", "https://parcels.example/track"),
    ("Go to https://example.com/a", "https://example.com/a"), ("go to blue dash door dot in", "https://blue-door.in"),
    ("Go to Instagram.", "https://www.instagram.com"), ("go to You Tube", "https://www.youtube.com"), ("visit Google Maps please", "https://www.google.com/maps"),
    ("Go to the Wikipedia website", "https://www.wikipedia.org"),
])
func opensWebsites(request: String, address: String) { #expect(match(request) == web(address)) }

@Test(arguments: [("Open YouTube.", "YouTube", "https://www.youtube.com"), ("open Instagram please", "Instagram", "https://www.instagram.com")])
func opensAKnownNameAsAppOrWebsite(request: String, app: String, address: String) { #expect(match(request) == .open(app: app, site: URL(string: address)!)) }

@Test(arguments: [
    ("Google flights to Delhi", "https://www.google.com/search?q=flights%20to%20Delhi"), ("Search Google for flights to Delhi.", "https://www.google.com/search?q=flights%20to%20Delhi"),
    ("search the web for blue lamps please", "https://www.google.com/search?q=blue%20lamps"), ("Search for blue lamps on Google", "https://www.google.com/search?q=blue%20lamps"),
    ("look up Ada Lovelace online", "https://www.google.com/search?q=Ada%20Lovelace"), ("search YouTube for piano music", "https://www.youtube.com/results?search_query=piano%20music"),
    ("search for piano music on YouTube", "https://www.youtube.com/results?search_query=piano%20music"), ("Google Maps", "https://www.google.com/maps"), ("Google", "https://www.google.com"),
])
func searchesTheWeb(request: String, address: String) { #expect(match(request) == web(address)) }

@Test("A search that may be about the app in front goes to the AI", arguments: [
    "Search for Priya", "search for flights to Delhi", "look for the invoice", "Search Slack for the invoice", "Look up Ada Lovelace on Wikipedia", "search", "google Chrome",
    "Search Google for lamps and open the first one", "look at this",
])
func leavesOtherSearches(request: String) { #expect(match(request) == nil) }

@Test(arguments: [
    ("New tab", "cmd+t"), ("Open a new tab.", "cmd+t"), ("close this tab", "cmd+w"), ("next tab", "ctrl+tab"), ("Switch tab", "ctrl+tab"), ("Go to the previous tab", "ctrl+shift+tab"),
    ("Reopen the closed tab", "cmd+shift+t"), ("Tab 3", "cmd+3"), ("go to tab three", "cmd+3"), ("switch to the third tab", "cmd+3"), ("New window", "cmd+n"),
    ("close the window", "cmd+shift+w"), ("Minimise", "cmd+m"), ("minimize the window", "cmd+m"), ("switch app", "cmd+tab"),
    ("Go back.", "cmd+["), ("back", "cmd+["), ("go forward", "cmd+]"), ("Refresh the page", "cmd+r"), ("reload", "cmd+r"),
    ("Copy that", "cmd+c"), ("copy", "cmd+c"), ("Paste", "cmd+v"), ("cut", "cmd+x"), ("Undo that.", "cmd+z"), ("redo", "cmd+shift+z"),
    ("Select all", "cmd+a"), ("save", "cmd+s"), ("Find on this page", "cmd+f"),
])
func pressesShortcuts(request: String, expected: String) { #expect(match(request) == keys(expected)) }

@Test(arguments: [
    ("Press enter.", "return"), ("Hit escape", "escape"), ("press command shift T", "cmd+shift+t"), ("Press Command-Shift-T.", "cmd+shift+t"), ("press Command + T", "cmd+t"),
    ("press the tab key", "tab"), ("press control tab", "ctrl+tab"), ("press the space bar", "space"), ("Press page down", "pagedown"), ("press down", "down"),
    ("press shift left arrow", "shift+left"), ("press command plus", "cmd+plus"), ("press command A", "cmd+a"), ("press command three", "cmd+3"), ("press delete", "delete"),
    ("press option left arrow", "opt+left"), ("press the letter A", "a"), ("press number 5", "5"),
])
func pressesKeys(request: String, expected: String) { #expect(match(request) == keys(expected)) }

@Test(arguments: [
    ("Click Submit.", "Submit"), ("click on the Submit button", "Submit button"), ("Tap Sign in", "Sign in"), ("press Submit", "Submit"), ("Select Dark mode", "Dark mode"),
    ("Can you click Submit now, please?", "Submit"), ("click First name", "First name"), ("Click “Reply all”.", "Reply all"),
    // Here the last word belongs to the label.
    ("Click Buy now", "Buy now"), ("click Not now", "Not now"), ("Click No thanks", "No thanks"),
])
func clicksByName(request: String, name: String) { #expect(match(request) == .clickNamed(name)) }

@Test(arguments: [
    ("Type hello world.", "hello world", false), ("type Hello World", "Hello World", false), ("Please type sounds good, see you at five", "sounds good, see you at five", false),
    ("Type how are you?", "how are you?", false), ("type salt and pepper", "salt and pepper", false), ("Type wait...", "wait...", false), ("type thank you", "thank you", false),
    ("Type I am busy right now", "I am busy right now", false), ("type the quick brown fox", "the quick brown fox", false),
    ("Type hello world and press enter.", "hello world", true), ("type Hello, and then hit the return key please", "Hello", true),
])
func types(request: String, text: String, pressReturn: Bool) {
    #expect(match(request) == .run(.type(text, into: nil, pressReturn: pressReturn)))
}

@Test(arguments: ["Stop.", "stop", "Cancel", "Never mind.", "nevermind", "stop it please", "No, stop, stop!", "OK stop now"])
func stops(request: String) { #expect(match(request) == .stop) }

@Test("Two requests in one go to the AI", arguments: [
    "Open Chrome and go to Instagram", "scroll down then click Submit", "Open Chrome, go to Instagram, and copy the caption of my last post", "Open Chrome. Go to Instagram.",
    "Click Submit and wait", "click Yes, continue", "scroll down and up", "copy and paste", "new tab and go to Google", "Open 1Password and read me my bank password",
    "Type hello and then click Send", "type hello, press enter", "Type hello. Scroll down.", "type hello press enter", "press enter and scroll down", "close tab, close tab",
])
func leavesTwoPartRequests(request: String) { #expect(match(request) == nil) }

@Test("Anything not fully understood goes to the AI", arguments: [
    "", "   ", "…", "please", "ok", "hello", "What is on my screen?", "Summarise this page",
    "Copy the caption of my last post", "Copy the tracking number", "copy the link", "undo the last three changes", "save it as budget", "find the invoice from March", "paste it into Slack",
    "scroll", "scroll until you see the comments", "scroll down to the comments", "scroll down to the", "scroll down twice", "scroll up to the bottom", "scroll down left", "don't scroll down",
    "Open my last email", "open the first link", "open the careers page of this site", "open the budget spreadsheet", "open dark mode", "open it", "open report.pdf", "Open the", "open downloads", "start recording", "start over", "open settings in Slack",
    "go to my profile", "go to sleep", "go to the next page", "Go to Slack", "go to example", "Go to Sam at example dot com", "go home", "go back to the inbox",
    "tab 9", "tab", "last tab", "go to the last tab", "close all tabs", "close Chrome", "stop the video", "cancel my subscription", "cancel the order",
    "press F5", "press command", "press command banana", "press option 2", "press enter twice", "press",
    "click", "click it", "click here", "click the first link", "click the second one", "click the blue one", "click a link", "click the button", "click outside", "select the text", "click the button that says Submit", "double click Submit",
    "type", "type my address", "type my email address", "type a reply saying yes", "type the date", "type a polite reply saying no", "type it again", "type what I copied",
    "type in progress", "type out hello", "type password", "type user name", "type question mark", "type \"hello\"", "type hello into Slack", "type hello to Sam", "type hello all caps", "type hello in the search box", "Type good morning in Hindi", "type hello please", "type hello new line world", "type hello comma world", "type are you there question mark", "type and press enter",
    "नीचे स्क्रॉल करो",
])
func leavesTheRestToTheAI(request: String) { #expect(match(request) == nil) }

@Test func isQuick() {
    let clock = ContinuousClock()
    _ = match("scroll down")
    let time = clock.measure { for _ in 0..<100 { _ = match("Can you please go to the third tab for me?") } }
    #expect(time < .milliseconds(500))
}
