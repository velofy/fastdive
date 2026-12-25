@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// The tour from start to end, with a Mac and a person that are only played. See `Trial`.
@MainActor
@Suite(.serialized)
struct TourTests {
    @MainActor
    private final class World {
        var now = Tour.Around()
        /// Each line that it said, in turn.
        var said: [String] = []
        var scenes: [Script.Scene] = []
    }

    @MainActor
    private final class Far: Caller {
        var last = ""
        func says(_ text: String) {}
        func asks(_ question: String, _ detail: String, grave: Bool) {}
        func ends(_ text: String) { last = text }
    }

    private let mac = Trial()
    private let dive: Dive
    private let world = World()
    private let tour: Tour

    init() {
        for key in ["toured", "newcomer", "news"] { UserDefaults.standard.removeObject(forKey: key) }
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        tour = Tour(dive, around: { [world] in world.now }, on: CGSize(width: 1512, height: 982), hurry: 100)
        dive.connect()
    }

    private func soon(_ seconds: Double = 10, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            if dive.guide != nil, !dive.words.isEmpty, world.said.last != dive.words { world.said.append(dive.words) }
            if let scene = tour.scene, world.scenes.last != scene { world.scenes.append(scene) }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return true
    }

    private func hear(_ text: String) {
        dive.voice.began = Date()
        let words = text.split(separator: " ")
        for i in words.indices { dive.voice.onWords?(words[...i].joined(separator: " ")) }
        dive.voice.onEnd?(text)
    }

    /// The tour has come to this scene, and has begun with it.
    private func comes(_ scene: Script.Scene, _ show: Script.Show = .tour) async {
        tour.start(show)
        for next in show.scenes {
            #expect(await soon { tour.scene == next && (next == .pay ? dive.question != nil : !dive.words.isEmpty) })
            if next == scene { return }
            tour.skip()
            _ = await soon { tour.scene != next }
        }
    }

    /// Nothing is left of the tour, and Claude has heard nothing of it.
    private func isOver() async -> Bool { await soon { tour.scene == nil && dive.guide == nil && dive.ink.isEmpty && dive.question == nil && dive.open == 0 } }

    nonisolated static let all = Script.Show.tour.scenes

    @Test func withoutAWordItGoesOnByItself() async {
        tour.start(.tour)
        #expect(await soon { tour.scene != nil })
        #expect(await soon(30) { tour.scene == nil })
        #expect(world.scenes == Self.all)
        #expect(world.said == Script.hello + [Script.draws, Script.wipe, Script.wipeHelp, Script.wipedAlone, Script.unanswered, Script.focus, Script.end])
        #expect(await isOver())
        #expect(dive.phase == .idle && dive.words.isEmpty && !dive.formal && mac.requests.isEmpty && mac.steps.isEmpty)
    }

    @Test func theShortOne() async {
        tour.start(.news)
        #expect(await soon { tour.scene != nil })
        #expect(await soon(30) { tour.scene == nil })
        #expect(world.scenes == Script.Show.news.scenes && mac.requests.isEmpty)
    }

    @Test func theyTakePart() async {
        tour.start(.tour)
        #expect(await soon { dive.words == Script.wipe })
        hear("Fastdive, clear it")
        #expect(dive.ink.isEmpty)
        #expect(await soon { dive.words == Script.wiped })
        #expect(await soon { dive.question?.who == Script.practice })
        hear("yes")
        #expect(await soon { dive.words == Script.paid })
        #expect(await soon { dive.words == Script.focus })
        hear("Fastdive, focus mode")
        #expect(dive.formal)
        #expect(await soon { dive.words == Script.focused })
        #expect(await soon { dive.words == Script.endFocused })
        #expect(await isOver())
        #expect(mac.requests.isEmpty && mac.steps.isEmpty)
    }

    @Test(arguments: [("no", Script.declined), ("stop", Script.declined), ("Fastdive, no", Script.declined)])
    func aNoIsANo(_ said: String, _ answer: String) async {
        await comes(.pay)
        hear(said)
        #expect(await soon { dive.words == answer })
    }

    @Test(arguments: all) func nextGoesOn(_ scene: Script.Scene) async {
        await comes(scene)
        hear("next")
        #expect(await soon(0.5) { tour.scene != scene && dive.question == nil || tour.scene == .pay && scene != .pay })
        if let i = Self.all.firstIndex(of: scene), i + 1 < Self.all.count { #expect(tour.scene == Self.all[i + 1]) } else { #expect(await isOver()) }
        #expect(mac.requests.isEmpty && mac.steps.isEmpty)
    }

    @Test(arguments: all) func escapeEndsIt(_ scene: Script.Scene) async {
        await comes(scene)
        dive.watch.onEscape?()
        #expect(await isOver())
        #expect(dive.phase == .idle && dive.words.isEmpty && mac.requests.isEmpty && mac.steps.isEmpty)
    }

    @Test(arguments: all) func stopEndsIt(_ scene: Script.Scene) async {
        await comes(scene)
        hear("Fastdive, stop the tour")
        #expect(await isOver())
        #expect(dive.words.isEmpty && mac.requests.isEmpty)
    }

    @Test(arguments: all) func aRealRequestWins(_ scene: Script.Scene) async {
        await comes(scene)
        hear("Fastdive, open Safari")
        #expect(tour.scene == nil && dive.guide == nil)
        #expect(await soon { mac.steps == ["Open Safari"] })
        #expect(await isOver())
    }

    @Test(arguments: all) func aCallEndsIt(_ scene: Script.Scene) async {
        await comes(scene)
        world.now.call = true
        #expect(await isOver())
        #expect(dive.words.isEmpty && dive.phase == .idle)
    }

    @Test func aFilmAndALockedScreenEndIt() async {
        await comes(.draw)
        world.now.full = true
        #expect(await isOver())
        world.now.full = false
        await comes(.draw)
        world.now.away = true
        #expect(await isOver())
    }

    @Test func whatWasThereWhenTheyAskedDoesNotEndIt() async {
        world.now.call = true
        await comes(.draw)
        #expect(await soon { tour.scene == .wipe })
    }

    @Test func aRequestFromElsewhereWins() async {
        await comes(.focus)
        let far = Far()
        #expect(dive.take("open Safari", from: far) == nil)
        #expect(await soon { mac.steps == ["Open Safari"] })
        #expect(await isOver())
    }

    @Test func whoTypesIsLeftAlone() async {
        await comes(.hello)
        world.now.typing = true
        try? await Task.sleep(for: .milliseconds(150))
        #expect(tour.scene == .hello)
        world.now.typing = false
        #expect(await soon { tour.scene == .draw })
        world.now.typing = true
        #expect(await isOver())
        #expect(dive.words == Script.busy)
    }

    @Test(arguments: ["oh that looks nice", "amazing", "wow", "what did she say", "yes", "okay"])
    func talkChangesNothing(_ text: String) async {
        await comes(.focus)
        hear(text)
        #expect(tour.scene == .focus && dive.phase == .idle && dive.words == Script.focus && mac.requests.isEmpty)
    }

    @Test func onlyTheNameChangesNothing() async {
        await comes(.focus)
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive")
        #expect(dive.phase == .listening)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(tour.scene == .focus)
        hear("Fastdive, focus mode")
        #expect(await soon { dive.words == Script.focused })
    }

    @Test(arguments: [true, false]) func withOthersItNeedsTheName(_ film: Bool) async {
        await comes(.draw)
        if film { mac.shared = true } else { dive.formal = true }
        hear("next")
        #expect(tour.scene == .draw)
        hear("Fastdive, next")
        #expect(await soon { dive.words == Script.wipe })
        hear("clear it")
        // To wipe does no harm, so a film is no reason to ask for the name.
        if film { return #expect(dive.ink.isEmpty) }
        #expect(!dive.ink.isEmpty)
        #expect(await soon { dive.words == Script.wipeName })
        hear("Fastdive, clear it")
        #expect(await soon { dive.words == Script.wiped })
    }

    @Test func theNameCanStayOut() async {
        await comes(.wipe)
        hear("clear it")
        #expect(await soon { dive.words == Script.wipedNameless })
    }

    @Test func aClosedEarIsNoTrouble() async {
        world.now.ear = .key
        tour.start(.tour)
        #expect(await soon(30) { world.scenes.last == .end && dive.guide == nil })
        #expect(world.said.contains(Script.wipeKey) && world.said.contains(Script.closed) && !world.said.contains(Script.focus))
        world.now.ear = .deaf("No microphone gives any sound.")
        tour.start(.tour)
        #expect(await soon { dive.words == "No microphone gives any sound. " + Script.wipedDeaf })
    }

    @Test func anotherQuestionComesFirst() async {
        await comes(.focus)
        async let answer = dive.ask(.init(title: "Push to main?", who: "Claude Code"))
        #expect(await soon { dive.question?.title == "Push to main?" })
        // Time stands still.
        try? await Task.sleep(for: .milliseconds(400))
        #expect(tour.scene == .focus)
        dive.watch.onEscape?()
        #expect(await answer == nil)
        #expect(await soon { tour.scene == .focus && dive.words == Script.focus })
    }

    @Test func newsWaitsForTheEnd() async {
        await comes(.end)
        dive.announce("The download is done.")
        #expect(dive.words == Script.end)
        tour.stop()
        #expect(await soon { dive.words == "The download is done." })
    }

    // MARK: The way in

    @Test(arguments: ["Fastdive, show me what you can do", "Fastdive, demo", "kya kya kar sakte ho"])
    func itStartsWhenTheyAsk(_ text: String) async {
        hear("Fastdive, " + text)
        #expect(await soon { tour.scene == .hello && !dive.words.isEmpty })
        #expect(mac.requests.isEmpty)
    }

    @Test(arguments: ["Fastdive, show me what you can do with this table", "Fastdive, send him the demo"])
    func otherWordsGoToClaude(_ text: String) async {
        hear(text)
        #expect(await soon { mac.requests.count == 1 })
        #expect(tour.scene == nil)
    }

    @Test func newPeopleGetItOnce() async {
        UserDefaults.standard.set(true, forKey: "newcomer")
        world.now.typing = true
        tour.begin()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(tour.scene == nil)
        world.now.typing = false
        #expect(await soon { tour.scene == .hello })
        tour.stop()
        tour.begin()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(tour.scene == nil && dive.words.isEmpty)
    }

    @Test func whoBeginsAloneIsNotInterrupted() async {
        UserDefaults.standard.set(true, forKey: "newcomer")
        world.now.typing = true
        tour.begin()
        hear("Fastdive, open Safari")
        world.now.typing = false
        #expect(await soon { dive.words == Script.later })
        #expect(tour.scene == nil && mac.steps == ["Open Safari"])
    }

    @Test func othersHearOnlyThatThereIsSomethingNew() async {
        tour.begin()
        #expect(await soon { dive.words == Script.offer })
        #expect(tour.scene == nil)
        hear("Fastdive, what’s new?")
        #expect(await soon { tour.scene == .news })
        tour.stop()
        tour.begin()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(dive.words.isEmpty)
    }

    // MARK: Where things go

    nonisolated static let displays = [(1024, 640), (1280, 800), (1512, 982), (1920, 1080), (3440, 1440), (3840, 2160), (1080, 1920)]

    @Test(arguments: displays) func everythingFits(_ w: Int, _ h: Int) {
        let display = CGRect(x: 0, y: 0, width: w, height: h)
        let icons = [nil, CGRect(x: w - 420, y: 0, width: 34, height: 33), CGRect(x: w / 4, y: 0, width: 34, height: 24), CGRect(x: w - 36, y: 0, width: 34, height: 24)]
        for icon in icons {
            for (scenes, formal) in [([.hello], false), ([.news], false), ([.draw, .wipe], false), ([.focus], true), ([.focus], false), ([.end], false), ([.more], false)] as [([Script.Scene], Bool)] {
                let ink = Ink(), board = Script.Board(size: display.size, icon: icon, clock: nil)
                for scene in scenes { Script.drawings(scene, on: board, formal: formal).forEach { ink.add($0, on: display) } }
                #expect(!ink.drawings.isEmpty)
                let place = Script.place(scenes.last!, on: board)
                // The mascot, and four lines of words under it.
                let kept = CGRect(x: place.x - 160, y: place.y - 40, width: 320, height: 160)
                #expect(display.contains(kept))
                let texts = ink.drawings.filter { $0.size > 0 }
                for (i, d) in ink.drawings.enumerated() {
                    #expect(display.contains(d.bounds.insetBy(dx: 14, dy: 14)) && !d.bounds.intersects(kept), "\(scenes) \(w) \(d.bounds)")
                    for other in texts where d.size > 0 && other.id != d.id { #expect(!d.bounds.insetBy(dx: 10, dy: 12).intersects(other.bounds.insetBy(dx: 10, dy: 12)), "\(scenes) \(w) \(i)") }
                }
            }
        }
    }

    @Test func anIconThatNobodySeesIsNotCircled() {
        let display = CGRect(x: 1512, y: -100, width: 1512, height: 982)
        func seen(_ x: Double, _ y: Double = -100, right: CGFloat? = 663) -> Bool { Script.seen(CGRect(x: x, y: y, width: 34, height: 33), on: display, right: right) != nil }
        #expect(seen(2600) && Script.seen(CGRect(x: 2600, y: -100, width: 34, height: 33), on: display, right: 663)?.minX == 1088)
        // Behind the notch, on the other display, above the top, and not in a menu bar.
        #expect(!seen(2300) && seen(2300, right: nil) && !seen(1100) && !seen(2600, -133) && !seen(2600, 400))
        #expect(Script.seen(nil, on: display, right: nil) == nil)
    }
}
