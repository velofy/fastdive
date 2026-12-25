import AppKit
import FastdiveKit

/// A part that performs on the screen. A request of the person ends it.
@MainActor
protocol Guide: AnyObject {
    /// Where the mascot stands, on the screen.
    var place: CGPoint { get }
    /// All that somebody said in one go. The answer is whether that was for the guide.
    func hears(_ text: String) -> Bool
    /// Somebody pressed Escape. The answer is whether that was for the guide.
    func escapes() -> Bool
}

/// Shows new people what Fastdive can do, on their own screen, with its voice and its pen. They
/// take part by speaking. It needs no model and no network. The words are in `Script`.
@MainActor
final class Tour: Feature, Guide {
    /// What goes on around it. A test plays that.
    struct Around {
        enum Ear: Equatable {
            case open
            /// Only the shortcut opens it.
            case key
            /// It should be open, and this is in the way.
            case deaf(String)
        }

        var ear = Ear.open
        var call = false, full = false, typing = false, away = false
        /// Nobody wants a tour now.
        var isBad: Bool { call || full || away }
    }

    /// What it shows right now.
    @Live private(set) var scene: Script.Scene?
    private(set) var place = CGPoint.zero
    private let dive: Dive
    private let around: () async -> Around
    /// Its icon in the menu bar.
    private let icon: () -> NSWindow?
    /// The size of a display that is only played.
    private let size: CGSize?
    /// How many times faster than usual all waits are, for tests.
    private let hurry: Double
    private let memory = UserDefaults.standard
    private var playing: Task<Void, Never>?
    /// It waits for a good moment to begin by itself.
    private var waiting = false
    private var asking: Task<Void, Never>?
    private var skipped = false
    /// Its last words, to show them again.
    private var words = (text: "", mood: Face.Mood.calm)
    /// Somebody wiped the drawing: with the name, or without it. Or the name was missing and needed.
    private enum Wiped { case named, nameless, refused }
    private var wiped: Wiped?
    /// The answer to the pretend payment. Inside, nil is that nobody gave one.
    private var reply: Bool??
    /// What went on when it began.
    private var begun = Around()

    init(_ dive: Dive, icon: @escaping () -> NSWindow? = { nil }, around: (() async -> Around)? = nil, on size: CGSize? = nil, hurry: Double = 1) {
        self.dive = dive
        self.hurry = hurry
        self.around = around ?? { await Self.now(dive) }
        (self.icon, self.size) = (icon, size)
        dive.takers.append { [weak self] in self?.takes($0) ?? false }
        dive.onNote.append { [weak self] in if case .asked(let text, _) = $0 { self?.asked(text) } }
        // Who has to give the permissions first is new here. After Screen Recording the app starts
        // again, and all of them are there.
        if around == nil, memory.integer(forKey: "toured") == 0, !(Rights.hands && Rights.eyes && Voice.allowed) { memory.set(true, forKey: "newcomer") }
    }

    // MARK: The way in

    var offers: [Offer] {
        if scene != nil {
            return [Offer("Skip This Part", .does { [weak self] in self?.skip() }).with { $0.short = "Skip" },
                    Offer("End the Tour", .does { [weak self] in self?.stop() }).with { $0.short = "End" }]
        }
        let tour = Offer("Show Me Around", .does { [weak self] in self?.start(.tour) }).with { ($0.more, $0.short) = ("A tour on your own screen, in about a minute.", "Start") }
        return memory.bool(forKey: "news") ? [tour, Offer("What’s New", .does { [weak self] in self?.start(.news) }).with { ($0.more, $0.short) = ("What came with the last update.", "Show") }] : [tour]
    }

    /// New people get the tour, once. Others only hear that there is something new.
    func begin() {
        guard playing == nil, memory.integer(forKey: "toured") < Script.edition else { return }
        if memory.bool(forKey: "newcomer") { return start(.tour, asked: false) }
        waiting = true
        playing = Task {
            if await moment(asked: false, { dive.still && dive.question == nil }) {
                memory.set(Script.edition, forKey: "toured")
                memory.set(true, forKey: "news")
                dive.announce(Script.offer)
            }
            if !Task.isCancelled { (playing, waiting) = (nil, false) }
        }
    }

    func start(_ show: Script.Show, asked: Bool = true) {
        stop()
        guard dive.ready || !asked else { return dive.setUp() }
        waiting = !asked
        playing = Task { await play(show, asked: asked) }
    }

    /// Waits until it fits, and until `begins` says that it has begun. Who asked for it does not
    /// wait for long. Who did not is not disturbed.
    private func moment(asked: Bool, _ begins: () -> Bool) async -> Bool {
        var waited = 0.0
        while !Task.isCancelled, waited < (asked ? 60 : 600) {
            let now = await around()
            // The microphone opens a moment after the app does.
            let ready = if case .deaf = now.ear { waited > 6 } else { true }
            if !Task.isCancelled, dive.ready, asked || ready && !now.isBad && !now.typing, begins() { return true }
            let nap = asked ? 0.1 : 1
            try? await Task.sleep(for: .seconds(nap / hurry))
            waited += nap
        }
        return false
    }

    // MARK: The person

    /// The words that start it. Everything else that comes here is a real request.
    private func takes(_ text: String) -> Bool {
        let said = Talk.tour(text)
        guard said == .show || said == .news else { return false }
        dive.finish("")
        start(said == .show ? .tour : .news)
        return true
    }

    /// A real request wins, also one from elsewhere.
    private func asked(_ text: String) {
        if scene != nil { return stop() }
        // They found out how it works before it began, so it does not have to begin by itself.
        guard waiting, memory.bool(forKey: "newcomer") else { return }
        stop()
        guard Talk.tour(text) == .other else { return }
        remember()
        dive.announce(Script.later)
    }

    private func remember() {
        memory.set(Script.edition, forKey: "toured")
        for key in ["newcomer", "news"] { memory.removeObject(forKey: key) }
    }

    /// The question on the screen is the one for practice.
    private var practises: Bool { dive.question?.who == Script.practice }

    func hears(_ text: String) -> Bool {
        guard scene != nil else { return false }
        let request = Name.request(in: text)
        let all = request ?? text
        // In focus mode and with others in the room it needs the name, unless its ear is open for the person.
        let called = request != nil || dive.phase == .listening || !(dive.formal || dive.isShared)
        if Name.wipes(all), !practises {
            if !called {
                wiped = .refused
            } else {
                wiped = request == nil ? .nameless : .named
                dive.ink.wipe()
            }
            return true
        }
        guard called else { return false }
        // "Stop" is a no to the payment, and "focus mode" is for the question too.
        if practises, Talk.answer(all, grave: true) != .other || Talk.focus(all) != nil { return false }
        if let on = Talk.focus(all) {
            dive.formal = on
            return true
        }
        switch Talk.tour(all) {
        case .next: skip()
        case .stop: stop()
        default: return false
        }
        return true
    }

    func escapes() -> Bool {
        // The question of another part comes first.
        guard scene != nil, dive.question == nil || practises else { return false }
        stop()
        return true
    }

    func skip() {
        skipped = true
        asking?.cancel()
    }

    /// Ends it at once, wherever it is.
    func stop() {
        playing?.cancel()
        asking?.cancel()
        (playing, asking, waiting) = (nil, nil, false)
        guard scene != nil else { return }
        scene = nil
        dive.ink.wipe()
        dive.bow()
    }

    // MARK: The performance

    private func play(_ show: Script.Show, asked: Bool) async {
        var display = CGRect.zero
        guard await moment(asked: asked, {
            display = size.map { CGRect(origin: .zero, size: $0) } ?? Stage.flip(Self.screen.frame)
            place = Self.point(Script.place(show.scenes[0], on: .init(size: display.size)), on: display)
            guard dive.perform(self) else { return false }
            (scene, waiting) = (show.scenes[0], false)
            return true
        }) else {
            if !Task.isCancelled { (playing, waiting) = (nil, false) }
            return
        }
        remember()
        dive.wipe()
        begun = await around()
        let board = size == nil ? await Self.board(on: display, icon()) : Script.Board(size: display.size)
        for next in show.scenes {
            guard let now = await calm() else { return }
            (scene, skipped, wiped) = (next, false, nil)
            if next != .wipe { dive.ink.wipe() }
            place = Self.point(Script.place(next, on: board), on: display)
            if next == show.scenes[0] {
                words = ("", .calm)
                if !(await wait(Script.flight)) {
                    if Task.isCancelled { return }
                    continue
                }
            }
            if next != .focus || now.ear != .key {
                Script.drawings(next, on: board, formal: dive.formal).forEach { dive.ink.add($0, on: display) }
            }
            await play(next, board, now.ear)
            if Task.isCancelled { return }
        }
        stop()
    }

    private func play(_ scene: Script.Scene, _ board: Script.Board, _ ear: Around.Ear) async {
        switch scene {
        case .hello:
            for line in Script.hello { guard await say(line) else { return } }
        case .news: _ = await say(Script.news)
        case .draw: _ = await say(board.icon != nil ? Script.drawsIcon : board.clock != nil ? Script.drawsClock : Script.draws)
        case .wipe: await wipe(ear)
        case .pay: await pay()
        case .focus: await focus(ear)
        case .talk: _ = await say(Script.talk)
        case .end, .more:
            guard await say(dive.formal ? Script.endFocused : Script.end, .happy) else { return }
            _ = await wait(Script.stay, until: { dive.ink.isEmpty })
        }
    }

    /// They wipe the drawing themselves, with their voice.
    private func wipe(_ ear: Around.Ear) async {
        var help: String? = ear == .key ? Script.wipeKeyHelp : Script.wipeHelp
        var line: String? = ear == .key ? Script.wipeKey : Script.wipe
        if case .deaf(let why) = ear { (line, help) = (nil, why + " " + Script.wipedDeaf) }
        var refused = 0
        while let now = line {
            guard await say(now, .listening, until: { gone }), await wait(Script.patience, until: { gone }) else { return }
            if wiped == .refused, refused < 3 {
                (wiped, line, refused) = (nil, Script.wipeName, refused + 1)
            } else {
                (line, help) = (gone ? nil : help, nil)
            }
        }
        let alone = !dive.ink.isEmpty
        dive.ink.wipe()
        _ = await say(alone ? help ?? Script.wipedAlone : wiped == .nameless && ear == .open ? Script.wipedNameless : Script.wiped, .happy)
    }

    /// They said it, or the drawing is gone another way, such as with a click on its X.
    private var gone: Bool { wiped != nil || dive.ink.isEmpty }

    /// A payment that is none, with the same card and the same ear as a real one.
    private func pay() async {
        var ask = Script.pay
        ask.patience /= hurry
        reply = nil
        let card = Task { [dive, ask] in
            let answer = await dive.ask(ask)
            if !Task.isCancelled { reply = .some(answer) }
        }
        asking = card
        let on = await wait(300, until: { reply != nil })
        // After "next" the card goes first.
        if !on { await card.value }
        guard on, let answer = reply else { return }
        asking = nil
        _ = await say(answer == true ? dive.hearsYes ? Script.paid : Script.paidByClick : answer == false ? Script.declined : Script.unanswered, answer == true ? .happy : .calm)
    }

    private func focus(_ ear: Around.Ear) async {
        if ear == .key { return _ = await say(Script.closed) }
        let before = dive.formal
        guard await say(before ? Script.focusedBefore : Script.focus, until: { dive.formal != before }),
              await wait(Script.patience, until: { dive.formal != before }), dive.formal != before else { return }
        dive.ink.wipe()
        _ = await say(dive.formal ? Script.focused : Script.unfocused, .happy)
    }

    // MARK: Time

    /// Says one line, and leaves the person the time to hear or read it. False when the scene is over.
    private func say(_ text: String, _ mood: Face.Mood = .calm, until so: () -> Bool = { false }) async -> Bool {
        words = (text, mood)
        // The words show only when the pen is done.
        let read = Script.reading(text) + dive.ink.left, start = Date(), aloud = Script.aloud[text] ?? text
        guard dive.tell(text, mood, aloud: aloud) else { return await wait(read, until: so) }
        guard await wait(60, until: { !dive.talks || so() }) else { return false }
        let spoken = Date().timeIntervalSince(start)
        let heard = !dive.missed && spoken > Double(aloud.count) * 0.045
        return await wait(heard ? 0.6 : max(read - spoken, 0.6), until: so)
    }

    /// Lets so many seconds pass, or fewer when something is so. False when the scene is over. While
    /// the person speaks to it, or another part asks something, time stands still. After that its
    /// words come back.
    private func wait(_ seconds: Double, until so: () -> Bool = { false }) async -> Bool {
        let beat = 0.04
        var (left, look, apart) = (seconds, 1.0, false)
        while left > 0, !so() {
            if look <= 0 {
                look = 1
                if !fits(await around()) { return false }
            }
            if skipped || Task.isCancelled { return false }
            if dive.phase != .idle || dive.question != nil && !practises {
                apart = true
            } else {
                if apart { dive.tell(words.text, words.mood) }
                apart = false
                left -= beat
            }
            look -= beat
            try? await Task.sleep(for: .seconds(beat / hurry))
        }
        return !skipped && !Task.isCancelled
    }

    /// A call, or an app that fills the screen, ends it. What was there already when they asked for
    /// the tour does not.
    private func fits(_ now: Around) -> Bool {
        if Task.isCancelled { return false }
        if now.call && !begun.call || now.full && !begun.full || now.away {
            stop()
            return false
        }
        return true
    }

    /// Waits while the person types, and leaves them alone if that goes on. Then there is no answer.
    private func calm() async -> Around? {
        var waited = 0.0
        while waited < Script.calm {
            let now = await around()
            guard fits(now) else { return nil }
            if !now.typing { return now }
            try? await Task.sleep(for: .seconds(0.5 / hurry))
            waited += 0.5
        }
        guard !Task.isCancelled else { return nil }
        stop()
        dive.announce(Script.busy)
        return nil
    }

    // MARK: The Mac

    private static func now(_ dive: Dive) async -> Around {
        let ear: Around.Ear = dive.voice.problem.map { .deaf($0) } ?? (dive.voice.open ? .open : dive.always ? .deaf(Script.deaf) : .key)
        // Slides hide the menu bar, and films get a screen of their own.
        let hidden = !NSApp.currentSystemPresentationOptions.isDisjoint(with: [.hideMenuBar, .fullScreen])
        let front = Eyes.front
        let full = await Task.detached { Sights.isFull(front) }.value
        let typing = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < 2
        return Around(ear: ear, call: Room.isInCall, full: hidden || full, typing: typing, away: dive.away)
    }

    /// The one that the person looks at.
    private static var screen: NSScreen {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// What the menu bar of this display shows.
    private static func board(on display: CGRect, _ icon: NSWindow?) async -> Script.Board {
        let right = NSScreen.screens.first { Stage.flip($0.frame) == display }?.auxiliaryTopRightArea?.width
        var board = Script.Board(size: display.size)
        if let icon, icon.isVisible, icon.occlusionState.contains(.visible) { board.icon = Script.seen(Stage.flip(icon.frame), on: display, right: right) }
        if board.icon == nil { board.clock = Script.seen(await Task.detached { Sights.clock() }.value, on: display, right: right) }
        return board
    }

    /// A place on the display as windows count it.
    private static func point(_ p: CGPoint, on display: CGRect) -> CGPoint {
        Stage.flip(CGRect(origin: p, size: .zero).offsetBy(dx: display.minX, dy: display.minY)).origin
    }
}
