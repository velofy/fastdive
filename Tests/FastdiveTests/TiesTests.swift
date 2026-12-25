@testable import Fastdive
import FastdiveKit
import CoreGraphics
import Foundation
import Testing

/// Windows and controls that are only played: a window with a page that scrolls.
private final class Played: Desktop, @unchecked Sendable {
    static func thing(_ name: String) -> Thing { Thing(name as CFString) }

    let window = thing("window"), area = thing("area"), page = thing("page")
    var frame = CGRect(x: 100, y: 100, width: 800, height: 600)
    /// How far the page has gone. The app hears of a new place of its window later than the screen shows it.
    var scrolled = 0.0, late = CGVector.zero
    /// Where the controls are in the window before anything moves.
    var controls: [String: CGRect] = ["Pay": CGRect(x: 300, y: 300, width: 80, height: 20), "Total": CGRect(x: 300, y: 340, width: 80, height: 20), "Address": CGRect(x: 300, y: 500, width: 200, height: 20)]
    var gone: Set<String> = []
    /// A new control with the name of an old one.
    var again: [String: Thing] = [:]
    var silent = false, closed = false, away = false, dead = false
    var others: [Pane] = [], behind: [Pane] = []
    var tab = "Shop", front: Thing?
    private(set) var asked = 0
    var seen: Seen?

    private var move: CGVector { CGVector(dx: frame.minX - 100 - late.dx, dy: frame.minY - 100 - late.dy) }
    private var rim: CGRect { CGRect(x: 100, y: 150, width: 800, height: 550) }
    private func now(_ name: String) -> CGRect? { controls[name]?.offsetBy(dx: move.dx, dy: move.dy + scrolled) }

    /// Claude looks at the screen.
    func look(_ n: Int = 1) {
        let spots = controls.keys.sorted().map { Anchor(thing: again[$0] ?? Self.thing($0), role: "AXButton", name: $0, frame: now($0)!) }
        seen = Seen(look: n, pid: 7, window: window, title: tab, spots: [
            Anchor(thing: window, role: "AXWindow", frame: frame), Anchor(thing: area, role: "AXScrollArea", frame: rim.offsetBy(dx: move.dx, dy: move.dy)),
            Anchor(thing: page, role: "AXWebArea", frame: CGRect(x: 100 + move.dx, y: 150 + move.dy + scrolled, width: 800, height: 5000)),
        ] + spots)
    }

    var pane: Pane { Pane(id: 1, pid: 7, frame: frame, title: "Shop") }
    func panes() -> [Pane] { others + (closed || away ? [] : [pane]) + behind }
    func isClosed(_ id: CGWindowID, _ window: Thing?) -> Bool { closed }
    func place(of thing: Thing) -> Whereabouts {
        asked += 1
        if silent { return .silent }
        if thing == window { return .at(frame.offsetBy(dx: -late.dx, dy: -late.dy)) }
        if dead { return .gone }
        if thing == area { return .at(rim.offsetBy(dx: move.dx, dy: move.dy)) }
        if thing == page { return .at(CGRect(x: 100 + move.dx, y: 150 + move.dy + scrolled, width: 800, height: 5000)) }
        for name in controls.keys where thing == again[name] || (thing == Self.thing(name) && !gone.contains(name)) { return .at(now(name)!) }
        return .gone
    }
    func around(_ thing: Thing) -> [Anchor] { [Anchor(thing: page, role: "AXWebArea", frame: .null), Anchor(thing: area, role: "AXScrollArea", frame: .null)] }
    func hits(_ point: CGPoint, in pid: pid_t) -> [Anchor] {
        controls.keys.filter { now($0)!.contains(point) && (again[$0] != nil || !gone.contains($0)) && !dead }.map { Anchor(thing: again[$0] ?? Self.thing($0), role: "AXButton", name: $0, frame: now($0)!) }
    }
    func page(at point: CGPoint, in pid: pid_t) -> Thing? { front ?? page }
    func title(of window: Thing) -> String { tab }
    func listen(to pids: Set<pid_t>, _ wake: @escaping @Sendable () -> Void) {}
}

@Suite struct FollowerTests {
    private let mac = Played()
    private let follower: Follower
    private let clock = Clock()
    private final class Clock { var now = 100.0 }

    init() {
        mac.look()
        follower = Follower(mac)
    }

    /// A ring around a control, or words in an empty place.
    private func draw(_ id: Int, _ name: String? = nil, at mark: CGRect = CGRect(x: 600, y: 300, width: 100, height: 30)) {
        let about = name.map { mac.controls[$0]! }
        follower.add(.init(ids: id...id, mark: about?.insetBy(dx: -10, dy: -10) ?? mark, about: about), seen: mac.seen)
    }

    /// Frames of the display go by, and then the calm steps after them.
    @discardableResult
    private func go(_ frames: Int = 20) -> Follower.Step {
        for _ in 0..<frames {
            clock.now += 1.0 / 60
            _ = follower.step(at: clock.now)
        }
        clock.now += 0.25
        return follower.step(at: clock.now, calm: true, whole: true)
    }

    private func place(_ id: Int) -> Follower.Place { follower.items.first { $0.ids.contains(id) }!.place }

    @Test func nothingMovesByItself() {
        draw(0, "Pay")
        draw(1)
        let step = go()
        #expect(place(0) == .init() && place(1) == .init() && !step.moving && step.gone.isEmpty)
    }

    @Test func theyGoWithTheWindow() {
        draw(0, "Pay")
        draw(1)
        // The app has not heard of it yet.
        mac.frame.origin = CGPoint(x: 160, y: 80)
        mac.late = CGVector(dx: 60, dy: -20)
        _ = follower.step(at: clock.now, calm: true)
        clock.now += 1.0 / 60
        _ = follower.step(at: clock.now)
        #expect(place(0).x == 60 && place(0).y == -20 && place(1).x == 60)
        mac.late = .zero
        #expect(!go().moving)
        #expect(place(0) == .init(x: 60, y: -20) && place(1) == .init(x: 60, y: -20))
    }

    @Test func anAppThatMovesItsWindowByItself() {
        draw(0, "Pay")
        go()
        // The app knows first, and the screen a frame later.
        mac.late = CGVector(dx: -10, dy: 0)
        go(1)
        #expect(place(0) == .init())
        for i in 1...10 {
            mac.frame.origin.x = 100 + Double(i) * 10
            clock.now += 1.0 / 60
            _ = follower.step(at: clock.now)
            #expect(place(0).x == Double(i) * 10)
        }
        mac.late = .zero
        go()
        #expect(place(0) == .init(x: 100, y: 0))
    }

    @Test func theyGoWithThePageInTheSameFrame() {
        draw(0, "Pay")
        go()
        for _ in 0..<30 {
            mac.scrolled -= 3
            clock.now += 1.0 / 60
            #expect(follower.step(at: clock.now).moving)
            #expect(place(0).y == mac.scrolled)
        }
        #expect(place(0).shown == 1)
    }

    @Test func outOfViewTheyFadeAndComeBack() {
        draw(0, "Pay")
        mac.scrolled = -160
        go()
        // Half of the ring is over the edge now.
        #expect(place(0).shown > 0.2 && place(0).shown < 0.95)
        mac.scrolled = -900
        go()
        #expect(place(0) == .init(x: 0, y: -900, shown: 0))
        mac.scrolled = -20
        go()
        #expect(place(0) == .init(x: 0, y: -20, shown: 1))
    }

    @Test func wordsInAnEmptyPlaceStayInTheWindow() {
        draw(0)
        mac.scrolled = -200
        go()
        #expect(place(0) == .init())
    }

    @Test func wordsBesideARingGoAlong() {
        draw(0)
        draw(1, "Pay")
        mac.scrolled = -50
        go()
        #expect(place(0).y == -50 && place(1).y == -50)
    }

    @Test func manyDrawingsAskForOneThingAndTheWindow() {
        for i in 0..<9 { draw(i, ["Pay", "Total", "Address"][i % 3]) }
        mac.scrolled = -10
        go(3)
        mac.scrolled = -20
        clock.now += 1.0 / 60
        let before = mac.asked
        _ = follower.step(at: clock.now)
        #expect(mac.asked - before == 2)
        #expect((0..<9).allSatisfy { place($0).y == -20 })
    }

    @Test func aWindowOnTopHidesThem() {
        draw(0, "Pay")
        mac.others = [Pane(id: 9, pid: 8, frame: CGRect(x: 0, y: 0, width: 1400, height: 900), title: "Mail")]
        go()
        #expect(place(0).shown == 0)
        // Nobody asks an app about what cannot be seen.
        let before = mac.asked
        go()
        #expect(mac.asked - before <= 1)
        mac.others = []
        #expect(go().gone.isEmpty)
        #expect(place(0).shown == 1)
    }

    @Test(arguments: [
        Pane(id: 9, pid: 8, frame: CGRect(x: 0, y: 0, width: 1400, height: 900), layer: 101, title: "A menu"),
        Pane(id: 9, pid: 7, frame: CGRect(x: 0, y: 0, width: 1400, height: 900)),
        Pane(id: 9, pid: 8, frame: CGRect(x: 600, y: 0, width: 1400, height: 900), title: "Beside it"),
    ])
    func otherThingsDoNotHideThem(_ pane: Pane) {
        draw(0, "Pay")
        mac.others = [pane]
        go()
        #expect(place(0).shown == 1)
    }

    @Test func whatLayOverItBeforeDoesNotHideIt() {
        mac.others = [Pane(id: 9, pid: 8, frame: CGRect(x: 0, y: 0, width: 1400, height: 900), title: "A clear sheet")]
        draw(0, "Pay")
        go()
        #expect(place(0).shown == 1)
        // Once it was away, it is like any other window.
        let sheet = mac.others
        mac.others = []
        go()
        mac.others = sheet
        go()
        #expect(place(0).shown == 0)
    }

    @Test func aClosedWindowTakesThemAlong() {
        draw(0, "Pay")
        go()
        mac.closed = true
        go()
        #expect(go().gone == [0...0])
    }

    @Test func onAnotherSpaceTheyWait() {
        draw(0, "Pay")
        go()
        mac.away = true
        go()
        #expect(go(60).gone.isEmpty && place(0).shown == 0)
        mac.away = false
        go()
        #expect(place(0) == .init())
    }

    @Test func aPageMayMakeItsControlsNew() {
        draw(0, "Pay")
        go()
        mac.gone = ["Pay"]
        mac.again["Pay"] = Played.thing("another Pay")
        go()
        mac.scrolled = -30
        go()
        #expect(place(0) == .init(x: 0, y: -30))
    }

    @Test func aNeighbourTellsTheWayToo() {
        draw(0, "Pay")
        mac.gone = ["Pay"]
        go()
        mac.scrolled = -30
        go()
        #expect(place(0) == .init(x: 0, y: -30))
    }

    @Test func withoutTheirPageTheyGo() {
        draw(0, "Pay")
        go()
        mac.dead = true
        #expect(go(30).gone.isEmpty && place(0).shown == 0)
        clock.now += 11
        #expect(go().gone == [0...0])
    }

    @Test func aReloadedPageGetsThemBack() {
        draw(0, "Pay")
        go()
        mac.dead = true
        go(30)
        mac.dead = false
        go(30)
        #expect(place(0) == .init())
    }

    @Test func anAppThatHangsChangesNothing() {
        draw(0, "Pay")
        mac.scrolled = -40
        go()
        mac.silent = true
        go()
        #expect(place(0) == .init(x: 0, y: -40))
    }

    @Test func anotherTabHidesThem() {
        draw(0, "Pay")
        go()
        (mac.tab, mac.front) = ("News", Played.thing("another page"))
        go()
        go()
        #expect(place(0).shown == 0)
        (mac.tab, mac.front) = ("Shop", nil)
        go()
        go()
        #expect(place(0).shown == 1)
        // A title alone means nothing.
        mac.tab = "(1) Shop"
        go()
        #expect(place(0).shown == 1)
    }

    @Test func aDrawingThatComesLateIsStillInItsPlace() {
        // The person scrolled and moved the window while Claude was thinking.
        mac.scrolled = -60
        mac.frame.origin.x += 40
        draw(0, "Pay")
        go()
        #expect(place(0) == .init(x: 40, y: -60))
    }

    @Test func withoutAWindowTheyStandStill() {
        mac.seen = nil
        draw(0, "Pay")
        mac.scrolled = -60
        mac.frame.origin.x += 40
        mac.others = [Pane(id: 9, pid: 8, frame: CGRect(x: 0, y: 0, width: 1400, height: 900), title: "Mail")]
        let step = go()
        #expect(place(0) == .init() && !step.moving && step.gone.isEmpty)
    }

    @Test func itFindsWhatADrawingIsAbout() {
        let spots = mac.seen!.spots
        func name(_ about: CGRect?) -> String? { Follower.spot(for: .init(ids: 0...0, mark: .zero, about: about), in: spots)?.name }
        #expect(name(mac.controls["Pay"]) == "Pay")
        #expect(name(CGRect(x: 310, y: 345, width: 0, height: 0)) == "Total")
        #expect(name(CGRect(x: 386, y: 310, width: 0, height: 0)) == "Pay")
        #expect(name(CGRect(x: 700, y: 600, width: 0, height: 0)) == nil)
        #expect(name(nil) == nil)
    }
}

/// The same from what Claude draws to the screen.
@MainActor
@Suite(.serialized) struct TiesTests {
    @Test func aWholeWay() async {
        let mac = Trial(), desktop = Played(), dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        dive.connect()
        desktop.look()
        dive.ink.ties.desktop = desktop
        func soon(_ so: () -> Bool) async -> Bool {
            let last = Date() + 4
            while !so() {
                if Date() > last { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        func say(_ text: String) {
            dive.voice.began = Date()
            dive.voice.onWords?(text)
            dive.voice.onEnd?(text)
        }
        // The button is where Claude sees it.
        desktop.controls["New Note"] = CGRect(x: 10, y: 10, width: 80, height: 20)
        desktop.look()
        say("Fastdive, circle the button")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("scribble", #"{"items":[{"kind":"circle","id":1,"text":"Here"}],"say":"There it is."}"#)
        #expect(await soon { dive.ink.drawings.count == 2 })
        let id = dive.ink.drawings[0].id, ties = dive.ink.ties
        #expect(ties.texts.values.contains("Here"))
        #expect(await soon { ties.panes[id] != nil })
        desktop.frame.origin.x += 50
        #expect(await soon { ties.shift(of: id).dx == 50 })
        desktop.closed = true
        #expect(await soon { dive.ink.isEmpty })
        say("Fastdive, what is this")
        #expect(await soon { mac.requests.count == 2 && mac.requests[1].contains("wiped your drawings") })
    }
}
