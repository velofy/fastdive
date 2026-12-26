import AppKit
@testable import FastdiveKit
import Testing

/// Its own hand and its own windows: the settings in them are only for the person.
@MainActor
@Suite(.serialized)
struct OwnTests {
    private func step(_ json: String) throws -> Command { try JSONDecoder().decode(Command.self, from: Data(json.utf8)) }

    /// A hand whose events go nowhere, so that nothing happens on this Mac if a test finds a mistake.
    private final class Trial: @unchecked Sendable {
        let hands = Hands()
        var events: [CGEvent] = [], places: [CGPoint?] = []

        init(_ isOwn: @escaping @MainActor (CGPoint?) -> Bool) {
            hands.post = { [unowned self] in events.append($0) }
            hands.isOwn = { [unowned self] in places.append($0); return isOwn($0) }
        }

        func run(_ step: Command, at corner: CGPoint = .zero, turn: Int? = nil) async -> String? {
            await hands.run(step, on: CGRect(origin: corner, size: CGSize(width: 100, height: 100)), front: nil, turn: turn ?? hands.now)
        }
    }

    @Test(arguments: [
        #"{"do":"step","verb":"click","x":10,"y":10}"#,
        #"{"do":"step","verb":"double_click","x":10,"y":10}"#,
        #"{"do":"step","verb":"triple_click","x":10,"y":10}"#,
        #"{"do":"step","verb":"click","x":10,"y":10,"shift":true}"#,
        #"{"do":"step","verb":"right_click","x":10,"y":10}"#,
        #"{"do":"step","verb":"drag","x":10,"y":10,"x2":20,"y2":20,"way":[15,30,20,20],"opt":true}"#,
        #"{"do":"step","verb":"drag","x":10,"y":10,"x2":20,"y2":20}"#,
        #"{"do":"step","verb":"type","text":"no","x":10,"y":10}"#,
        #"{"do":"step","verb":"type","text":"no"}"#,
        #"{"do":"step","verb":"key","key":"space"}"#,
        #"{"do":"step","verb":"key","key":"comma","cmd":true}"#,
    ]) func itsHandStaysOut(_ json: String) async throws {
        let trial = Trial { _ in true }
        let answer = await trial.run(try step(json))
        #expect(answer?.contains("only the person can use that") == true)
        #expect(trial.events.isEmpty)
    }

    /// Text from a page could be let go in a field of the panel.
    @Test func nothingIsDroppedThere() async throws {
        let trial = Trial { $0 == CGPoint(x: 20, y: 20) }
        let answer = await trial.run(try step(#"{"do":"step","verb":"drag","x":10,"y":10,"x2":20,"y2":20}"#))
        #expect(answer != nil && trial.events.isEmpty)
    }

    @Test func everywhereElseItWorks() async throws {
        let trial = Trial { _ in false }
        #expect(await trial.run(try step(#"{"do":"step","verb":"key","key":"space"}"#)) == nil)
        #expect(trial.events.count == 2 && trial.events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == Hands.tag })
    }

    /// A window that goes away in time is no reason to give up.
    @Test func itWaitsForTheWindowToGo() async throws {
        var looks = 0
        let trial = Trial { _ in looks += 1; return looks < 4 }
        #expect(await trial.run(try step(#"{"do":"step","verb":"key","key":"space"}"#)) == nil)
        #expect(looks == 4 && trial.events.count == 2)
    }

    /// The place is where the click goes on the whole desktop, not on its display.
    @Test func itLooksAtTheRightPlace() async throws {
        let trial = Trial { _ in true }
        _ = await trial.run(try step(#"{"do":"step","verb":"click","x":10,"y":20}"#), at: CGPoint(x: 1000, y: 500))
        #expect(trial.places.first == CGPoint(x: 1010, y: 520))
    }

    /// The person can say stop while it waits.
    @Test func stopEndsTheWait() async throws {
        let trial = Trial { _ in true }
        let turn = trial.hands.now
        async let answer = trial.run(try step(#"{"do":"step","verb":"key","key":"space"}"#), turn: turn)
        try await Task.sleep(for: .milliseconds(60))
        trial.hands.halt()
        #expect(try await answer == "it was stopped")
        #expect(trial.events.isEmpty)
    }

    @Test func itKnowsItsOwnHand() throws {
        let source = CGEventSource(stateID: .privateState)
        let mine = try #require(CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true))
        #expect(!Own.isOwnHand(try #require(NSEvent(cgEvent: mine))))
        mine.setIntegerValueField(.eventSourceUserData, value: Hands.tag)
        #expect(Own.isOwnHand(try #require(NSEvent(cgEvent: mine))))
    }

    /// Under the icon hangs the menu with the same switches.
    @Test func theIconIsOneOfItsPlaces() {
        // Far outside of every display, and see-through.
        let icon = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 40, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        icon.isReleasedWhenClosed = false
        icon.alphaValue = 0
        let top = NSScreen.screens.first?.frame.height ?? 0
        Own.icon = { icon }
        defer {
            Own.icon = { nil }
            icon.orderOut(nil)
        }
        #expect(!Own.isHit(at: CGPoint(x: -8980, y: top + 8990)))
        icon.orderBack(nil)
        #expect(Own.isHit(at: CGPoint(x: -8980, y: top + 8990)))
        #expect(!Own.isHit(at: CGPoint(x: -8900, y: top + 8990)))
    }
}
