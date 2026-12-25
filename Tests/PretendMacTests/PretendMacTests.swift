import Core
import Foundation
import PretendMac
import Testing

private func find(_ label: String, in screen: ScreenSnapshot) throws -> ElementID {
    try #require(screen.elements.first { $0.label.hasPrefix(label) }?.id)
}

@Test func theInstagramTaskCanBeDone() async throws {
    let task = try #require(PretendTask.all.first { $0.name == "Instagram caption" })
    let mac = PretendMac(startingAt: task.startPage)
    _ = try await mac.perform(.openApp("Chrome"), window: nil, screen: nil)
    _ = try await mac.perform(.openURL(URL(string: "https://instagram.com")!), window: nil, screen: nil)
    for label in ["Profile", "Photo by Asha on December 21"] {
        let screen = try await mac.readScreen()
        _ = try await mac.perform(.click(find(label, in: screen)), window: nil, screen: screen)
    }
    let post = try await mac.readScreen()
    _ = try await mac.perform(.copyText(from: [find("Monsoon", in: post)]), window: nil, screen: post)
    #expect(task.passes(await mac.result, RunReport(request: task.request, outcome: .done(""))))
}

@Test func scrollingShowsWhatIsBelow() async throws {
    let mac = PretendMac(startingAt: "cafe")
    let top = try await mac.readScreen()
    #expect(!top.elements.contains { $0.label == "Careers" })
    _ = try await mac.perform(.scroll(.down, .page), window: nil, screen: nil)
    let below = try await mac.readScreen()
    #expect(below.elements.contains { $0.label == "Careers" })
}

@Test func theAddressBarOpensPagesAndSearches() async throws {
    let mac = PretendMac(startingAt: "new tab")
    var screen = try await mac.readScreen()
    _ = try await mac.perform(.type("en.wikipedia.org", into: find("Address", in: screen), pressReturn: true), window: nil, screen: screen)
    #expect(await mac.result.page == "wikipedia")
    screen = try await mac.readScreen()
    _ = try await mac.perform(.type("Ada Lovelace", into: find("Search Wikipedia", in: screen), pressReturn: true), window: nil, screen: screen)
    #expect(await mac.result.page == "ada")
}

@Test func sendingRecordsTheText() async throws {
    let mac = PretendMac(startingAt: "slack")
    let screen = try await mac.readScreen()
    _ = try await mac.perform(.type("Running late", into: find("Message to Priya", in: screen), pressReturn: true), window: nil, screen: screen)
    #expect(await mac.result.events == ["sent: Running late"])
}

@Test func oldScreensAreRefused() async throws {
    let mac = PretendMac(startingAt: "cafe")
    let old = try await mac.readScreen()
    _ = try await mac.readScreen()
    await #expect(throws: MacError.screenIsOld) { try await mac.perform(.click(ElementID(1)), window: nil, screen: old) }
}

@Test func withoutControlOnlyOpeningWorks() async throws {
    let mac = PretendMac(startingAt: "cafe", allowsControl: false)
    await #expect(throws: MacError.controlNotAllowed) { try await mac.readScreen() }
    await #expect(throws: MacError.controlNotAllowed) { try await mac.perform(.scroll(.down, .page), window: nil, screen: nil) }
    _ = try await mac.perform(.openApp("Finder"), window: nil, screen: nil)
    #expect(await mac.result.page == "finder")
}
