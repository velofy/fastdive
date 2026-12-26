import AppKit
import CFastdive
import FastdiveKit
import Observation

/// Somebody who asks from elsewhere, by text or in a call.
@MainActor
protocol Caller: AnyObject {
    /// Words while it still works.
    func says(_ text: String)
    /// It needs a yes or a no. A grave question is about something that is hard to undo.
    func asks(_ question: String, _ detail: String, grave: Bool)
    /// The request is over.
    func ends(_ text: String)
    /// The person is at the Mac, so a question is read aloud and answered there.
    var here: Bool { get }
    /// Tells one person elsewhere from another, because nobody takes back what was done for somebody else.
    var who: String { get }
}

extension Caller {
    var here: Bool { false }
    var who: String { "phone" }
}

/// Writes down what is said, so that none of it is a request.
@MainActor
protocol Scribe: AnyObject {
    /// All words so far of somebody who speaks. The last ones can still change.
    func hears(_ text: String)
    /// All words, after a pause.
    func takes(_ text: String)
    /// Somebody else ended it, such as the person with Escape.
    func stops()
}

/// Joins the parts: the engine decides, and this carries out its commands on the Mac.
@MainActor
@Observable
final class Dive {
    enum Link: Equatable { case checking, missing, signedOut, starting, ready, offline(String) }
    enum Phase { case idle, listening, working }
    struct Question: Equatable {
        let n: Int, title: String, detail: String
        /// What it does, in the words of who asks. The name of the control stands in `detail`.
        var about = ""
        let grave: Bool
        /// Who wants to know, if that is not Fastdive itself.
        var who = ""
        /// Others can be heard too, or focus mode is on, so a spoken answer needs the name.
        var named = false
        /// It comes from `ask`, and not from the engine.
        var outside = false
        enum How: String, Codable { case click, voice, text }
        /// Which way the answer came, once there is one.
        var how: How?

        /// `about` as it is told. The model wrote it for a step of its own, so it can be wrong, and the
        /// step itself always comes before it.
        var reading: String { about.isEmpty || outside ? about : "As I read it: \(about)" }
        /// `detail` in so many letters, and whether that is not all of it.
        func start(_ most: Int) -> (text: String, isCut: Bool) { detail.count > most ? (detail.prefix(most) + "…", true) : (detail, false) }
    }

    /// A question of another part of the app, such as for a coding agent.
    struct Ask {
        let title: String
        var detail = "", about = "", who = ""
        var grave = true
        /// What it says aloud. Without it, that is the title and what it does.
        var aloud = ""
        /// After so many seconds nobody answers.
        var patience = 120.0
    }

    private(set) var link = Link.checking
    private(set) var phase = Phase.idle {
        didSet {
            if phase != .idle { warned(nil) }
            if phase != oldValue { onPhase?(phase) }
        }
    }
    private(set) var mood = Face.Mood.calm
    /// What the mascot says, or what it hears.
    private(set) var words = ""
    /// What it is at in a long request, in words for the person. They stand there instead of its steps.
    @ObservationIgnored private var aim = ""
    /// The words are only a hint to speak.
    private(set) var hinting = false
    private(set) var question: Question? {
        didSet {
            if let oldValue, oldValue.n != question?.n || oldValue.outside != question?.outside { left = Date() }
            onQuestion.forEach { $0(question) }
        }
    }
    /// When the last question went off the screen.
    @ObservationIgnored private var left = Date.distantPast
    /// What is drawn on the screen. It stays until the person wipes it.
    let ink = Ink()
    /// It drew something for this request, so it stays beside that.
    private(set) var drawn = false
    /// It holds the pen.
    var drawing: Bool { ink.moving && phase != .listening }
    /// Whether steps have run, so that the mascot belongs beside the pointer.
    private(set) var acting = false
    /// Where it writes down what is said, in the coordinates of events.
    private(set) var caret: CGRect?
    /// Listens all the time for its name.
    var always = UserDefaults.standard.object(forKey: "always") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(always, forKey: "always")
            if !always { talking = .distantPast }
            tend()
        }
    }
    private func note(_ note: Note) { onNote.forEach { $0(note) } }

    /// Says its answers aloud.
    var aloud = UserDefaults.standard.object(forKey: "aloud") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(aloud, forKey: "aloud")
            guard !aloud else { return }
            let rest = closing
            quieten()
            rest?()
        }
    }
    /// Focus mode: it does only what comes after its name. All other talk is not for it.
    var formal = UserDefaults.standard.bool(forKey: "formal") { didSet { UserDefaults.standard.set(formal, forKey: "formal") } }
    var show = UserDefaults.standard.bool(forKey: "show") { didSet { UserDefaults.standard.set(show, forKey: "show") } }
    /// Whether a spoken yes counts, and not only a click.
    var hearsYes = UserDefaults.standard.object(forKey: "hearsYes") as? Bool ?? true { didSet { UserDefaults.standard.set(hearsYes, forKey: "hearsYes") } }
    /// Whether a picture shows only the app in front.
    var narrow = UserDefaults.standard.bool(forKey: "narrow") {
        didSet {
            UserDefaults.standard.set(narrow, forKey: "narrow")
            eyes.narrow = narrow
        }
    }
    var careful = UserDefaults.standard.bool(forKey: "careful") { didSet { UserDefaults.standard.set(careful, forKey: "careful") } }
    /// How quickly its hand works.
    var pace = UserDefaults.standard.string(forKey: "pace").flatMap(Pace.init) ?? .balanced {
        didSet {
            UserDefaults.standard.set(pace.rawValue, forKey: "pace")
            hands.pace = pace
        }
    }
    /// What it thinks with.
    var brain = UserDefaults.standard.string(forKey: "brain").flatMap(Brain.init) ?? .code {
        didSet {
            UserDefaults.standard.set(brain.rawValue, forKey: "brain")
            if brain != oldValue { reconnect() }
        }
    }

    /// Who performs on the screen now, such as the tour.
    private(set) var guide: Guide?
    /// Nobody works, talks or performs, so the mascot rests in its corner.
    var still: Bool { phase == .idle && guide == nil }

    @ObservationIgnored var onPhase: ((Phase) -> Void)?
    @ObservationIgnored var onQuestion: [(Question?) -> Void] = []
    /// What happens in a request, for those who keep a record.
    enum Note {
        /// `remote` is a request by text or in a call.
        case asked(String, remote: Bool)
        /// The app that it was done in, and why it did not work, if so.
        case step(String, app: String, why: String?)
        case answered(Question, Bool?)
        case done(String, ok: Bool)
        /// The words were not for it after all, so they are forgotten.
        case aside
    }
    @ObservationIgnored var onNote: [(Note) -> Void] = []
    /// The step that the last note tells of, with all that it types.
    @ObservationIgnored private(set) var latest: Command?
    /// When its last step was over, and how many keys the person had pressed by then.
    @ObservationIgnored private var stepped = (at: Date.distantPast, keys: UInt32(0))
    /// This request began with the shortcut to talk.
    @ObservationIgnored private var keyed = false
    @ObservationIgnored var onSetup: (() -> Void)?

    let voice: Voice
    private let mouth: Mouth
    @ObservationIgnored private let face = Face()
    @ObservationIgnored let eyes = Eyes()
    @ObservationIgnored private let engine = Engine()
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private let hands = Hands()
    @ObservationIgnored let watch = Watch()
    /// The path of the program, or a key.
    @ObservationIgnored private var means: String?
    @ObservationIgnored private var checking = false
    /// The person wants to talk, and the brain is still being looked for.
    @ObservationIgnored private var wanted = false
    /// The last app in front that is not Fastdive.
    @ObservationIgnored private var other: NSRunningApplication?
    @ObservationIgnored private var fading: Task<Void, Never>?
    @ObservationIgnored private var dozing: Task<Void, Never>?
    @ObservationIgnored private var pressed: Date?
    /// The apps on this Mac, which dictionaries do not know.
    @ObservationIgnored private(set) var names: [String] = []
    /// A request is on its way, and whether one of its steps has run.
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var begun = false
    /// What was asked last, and when. More words right after it belong to it.
    @ObservationIgnored private var asked = (text: "", at: Date.distantPast)
    @ObservationIgnored private var prefix = ""
    /// What the person points at while they talk.
    @ObservationIgnored private var finger = Finger()
    /// Until then a request needs no name, because the two are talking.
    @ObservationIgnored private var talking = Date.distantPast
    /// Since the last answer, words were for somebody else.
    @ObservationIgnored private var strayed = false
    /// When it was done with the last request, and nobody has heard since then that it needs its name again.
    @ObservationIgnored private var last: Date?
    /// What is left to do for a request once the last words are said.
    @ObservationIgnored private var closing: (() -> Void)?
    /// The words that it could still say when the person cut in.
    @ObservationIgnored private var cut: String?
    /// The person began to answer while it still asked.
    @ObservationIgnored private var answered = false
    /// The person showed that they are done, so an open sentence is over too.
    @ObservationIgnored private var sure = false
    /// They said its name or pressed its key, so the words are for it.
    @ObservationIgnored private(set) var called = false
    /// The first words sounded like a request. The recognizer can still change them, so all of them
    /// have to.
    @ObservationIgnored private var doubted = false
    /// It has started early on what is being said.
    @ObservationIgnored private var guessed = false
    /// The steps that ran while the person still spoke, for those who keep a record. There is no request
    /// yet that they belong to.
    @ObservationIgnored private var early: [(step: Command, app: String, why: String?)] = []
    /// Other voices were in the room when the person began.
    @ObservationIgnored private var shared = false
    /// When the last of them was done. For one that is still under way, that is now.
    @ObservationIgnored private var led: Date?
    /// The words that may be all of the request.
    @ObservationIgnored private var enough = ""
    /// The apps that the engine wants left out of every picture. Before it says so, nothing is looked at.
    @ObservationIgnored private(set) var hide: [String]?
    /// When it began to wait for words, and what it said while it waits.
    @ObservationIgnored private var waiting = (since: Date.distantPast, hint: "")
    /// Nobody is there: the screen is locked or asleep.
    @ObservationIgnored private var locked = false
    @ObservationIgnored private var asleep = false
    var away: Bool { locked || asleep }
    /// Something starts by itself in a moment, unless the person puts it off. See `warn`.
    @ObservationIgnored private var warning: (id: Int, reply: (Bool?) -> Void)?
    /// Who asked for what it does now, if that was not somebody at the Mac.
    @ObservationIgnored private(set) var caller: Caller?
    /// They are not at the Mac.
    var remote: Bool { caller.map { !$0.here } ?? false }
    /// It is free for a request from elsewhere.
    @ObservationIgnored var onFree: (() -> Void)?
    /// Parts of the app that take a request themselves, without Claude. The first one that does says so.
    @ObservationIgnored var takers: [(String) -> Bool] = []
    /// Parts of the app that take a word in the middle of the work, which goes on.
    @ObservationIgnored var asides: [(String) -> Bool] = []
    /// One of them still works on the request, so the engine knows nothing of it.
    @ObservationIgnored private var taken = false
    /// Parts of the app that do the work of a tool. They get its input as JSON.
    @ObservationIgnored var tools: [String: (Data) async -> (ok: Bool, text: String)] = [:]
    /// While somebody dictates, all that is said goes there.
    @ObservationIgnored private(set) var scribe: Scribe?
    /// The person spoke to it while it worked, so that work still waits.
    @ObservationIgnored private var paused = false
    /// When the question came up. What was said before is no answer to it.
    @ObservationIgnored private var questioned = Date.distantPast
    /// Questions of other parts of the app, in turn. The first one may be on the screen.
    @ObservationIgnored private var asks: [(id: Int, ask: Ask, until: Date, reply: (Bool?) -> Void)] = []
    /// A question of another part has come in, also when it is not its turn yet.
    @ObservationIgnored var onAsk: (() -> Void)?
    @ObservationIgnored private var count = 0
    /// What it wants to say when it is free.
    @ObservationIgnored private var news: [String] = []

    /// What stands in for the Mac in a test.
    @ObservationIgnored private let trial: Trial?
    /// Whether others can be heard too.
    var isShared: Bool { trial?.shared ?? Room.isShared }
    private var hears: Bool { trial != nil || Voice.allowed }

    init(trial: Trial? = nil, voice played: Voice? = nil) {
        self.trial = trial
        voice = played ?? Voice()
        mouth = Mouth(voice.echo)
        eyes.narrow = narrow
        // Plain numbers stay, because they may be what the request is about, and the picture shows them too.
        eyes.mask = { Mask.hide($0, most: 5000, numbers: false) }
        hands.pace = pace
        engine.onLine = { [unowned self] in session?.send($0) }
        engine.onCommand = { [unowned self] in run($0) }
        watch.onStop = { [unowned self] in
            if phase == .listening { return leave() }
            release("Somebody is using your Mac, so I stopped. Ask me again when it’s free.")
            stop()
        }
        watch.onEscape = { [unowned self] in
            if guide?.escapes() == true { return phase == .listening ? leave() : () }
            if question?.outside == true { return answer(nil) }
            if warning != nil { return warned(false) }
            if phase == .listening { return leave() }
            stop()
            wipe()
        }
        watch.onDid = { [unowned self] in engine.event("did") }
        if trial == nil { ink.ties.desktop = RealDesktop(eyes) }
        ink.ties.onSeen = { [unowned self] _ in if phase == .idle, question == nil { watch.mode = quiet } }
        ink.ties.onGone = { [unowned self] gone in ink.drawings.allSatisfy { gone.contains($0.id) } ? wipe() : ink.drop(gone) }
        // Somebody speaks, so it listens. A film does not stop it.
        voice.onStart = { [unowned self] in
            guard mouth.busy, !isShared else { return }
            mouth.held = true
            // It goes on only if they are really done.
            voice.pause = 0.9
        }
        mouth.onQuiet = { [unowned self] in finish() }
        voice.onWords = { [unowned self] in heard($0) }
        voice.onHush = { [unowned self] in
            // The screen is ready then when the words are.
            if phase == .listening, let hide { eyes.glance(app: front, hide: hide) }
        }
        voice.onRead = { [unowned self] in read($0) }
        voice.onPause = { [unowned self] in
            read($0, still: true)
            guess($0)
        }
        voice.onEnd = { [unowned self] in ended($0) }
        voice.onProblem = { [unowned self] in
            guard phase == .listening else { return }
            (words, hinting, mood) = ($0, false, .sorry)
            fade(after: 4)
        }

        let center = NSWorkspace.shared.notificationCenter
        other = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app != .current else { return }
                self.other = app
                if self.phase != .idle { self.eyes.wake(app) }
            }
        }
        for change in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: change, object: nil, queue: .main) { [eyes] _ in eyes.forget() }
        }
        // Nobody is there while the screen is locked or asleep, so the ear closes.
        let lock = DistributedNotificationCenter.default()
        for (name, from, what, now) in [
            (NSWorkspace.screensDidSleepNotification, center, \Dive.asleep, true), (NSWorkspace.screensDidWakeNotification, center, \Dive.asleep, false),
            (Notification.Name("com.apple.screenIsLocked"), lock as NotificationCenter, \Dive.locked, true), (Notification.Name("com.apple.screenIsUnlocked"), lock, \Dive.locked, false),
        ] as [(Notification.Name, NotificationCenter, ReferenceWritableKeyPath<Dive, Bool> & Sendable, Bool)] {
            from.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?[keyPath: what] = now
                    self?.tend()
                }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [eyes] _ in eyes.forget() }
    }

    /// How loud it speaks, from 0 to 1.
    var speaking: Double { mouth.level }

    /// How the mascot looks right now. It looks up when it hears somebody, also when that is not
    /// for it.
    func pose(at time: TimeInterval, look: CGPoint) -> FdPose {
        let mood = drawing ? .working : mood == .calm && voice.live ? .listening : mood
        return face.pose(at: time, mood: mood, look: look, voice: voice.level, speech: speaking)
    }

    private var allowed: Bool { trial != nil || Rights.hands && Rights.eyes && Voice.allowed }

    /// Everything that Fastdive needs is there. The session may still be on its way.
    var ready: Bool { (link == .ready || link == .starting) && allowed }

    /// At rest on the screen, with an open ear.
    var resting: Bool { phase == .idle && voice.open }

    /// The app that the person works in.
    var front: NSRunningApplication? {
        let front = Eyes.front
        return front == .current ? other : front
    }

    // MARK: The brain

    /// The apps, by their bundles, and the sites where it asks before every step. See `Prompts`.
    func ask(in apps: [String], sites: [String]) { engine.event("strict", ["apps": apps, "sites": sites]) }

    /// How the person wants things done, and the browser that opens pages by itself. See `Ways`.
    func wants(_ lines: [String], browser: String) { engine.event("ways", ["lines": lines, "browser": browser]) }

    /// Finds what it thinks with, checks that it can be used, and starts a session.
    func connect() {
        if let trial {
            (means, link) = ("", .starting)
            watch.deaf = true
            engine.event("apps", ["names": trial.apps])
            return engine.event("start")
        }
        Task {
            await voice.prepare()
            // The ear could not open without a speech model.
            tend()
        }
        mouth.prepare()
        if link != .ready { link = .checking }
        let brain = brain
        Task {
            let (found, names) = await Task.detached { [hands] in
                hands.apps.scan()
                return (brain.check(), hands.apps.names)
            }.value
            // The person chose another one in the meantime.
            guard brain == self.brain else { return }
            self.names = names
            engine.event("apps", ["names": names])
            means = found.means
            switch found.state {
            case .ready:
                if link != .ready { link = .starting }
                engine.event("start")
            case .signedOut: link = .signedOut
            default: link = .missing
            }
            await voice.warm()
            tend()
            if wanted {
                wanted = false
                listen()
            }
        }
    }

    /// Lets go of the session, because the brain or its key is another one now.
    func reconnect() {
        // Called in the middle of work, it would go on with it, and the old session would stay.
        if paused { stop() }
        if phase == .listening { leave() } else { stop() }
        engine.event("rest")
        // No session starts before the new one is found, or a key could go to the wrong place.
        means = nil
        link = .checking
        connect()
    }

    /// Looks again, without a sign of it, while the person installs the program or signs in.
    func recheck() {
        guard brain.isProgram, !checking else { return }
        checking = true
        let brain = brain
        Task {
            let found = await Task.detached { brain.check() }.value
            checking = false
            guard brain == self.brain else { return }
            if found.state == .ready || (found.state == .signedOut) != (link == .signedOut) { connect() }
        }
    }

    /// The command that signs in, for Terminal.
    var signIn: String { brain.signIn(means) }

    /// Starts over with an empty conversation.
    func forget() {
        engine.event("fresh")
    }

    // MARK: The person

    /// The shortcut goes down. It opens an ear, or ends what is said.
    func press() {
        if phase == .listening { return finishListening() }
        pressed = Date()
        voice.held = true
        listen()
        keyed = true
    }

    /// The shortcut comes up. Held, it was a push to talk. After a tap, silence ends the request.
    func release() {
        defer { pressed = nil }
        voice.held = false
        if phase == .listening, let pressed, Date().timeIntervalSince(pressed) > 0.4 { finishListening() }
    }

    private func finishListening() {
        sure = true
        voice.finish()
    }

    func listen() {
        guard phase != .listening else { return }
        if phase == .working { stop() }
        if link == .checking, allowed {
            wanted = true
            return
        }
        guard ready else { return setUp() }
        attend(called: true)
        wait(for: show ? "What do you want to learn?" : "I’m listening")
    }

    /// Opens the ear, or closes it, as the settings and the moment want.
    func tend() {
        if trial != nil { return onPhase?(phase) ?? () }
        if always, ready, !away {
            voice.start(names: ["Fastdive"] + names)
        } else if away || (phase == .idle && Date() >= talking) {
            if phase == .listening || scribe != nil { leave() }
            voice.stop()
            mouth.held = false
        }
        onPhase?(phase)
    }

    /// Turns to the person. From here on, everything that they say is meant for it.
    private func attend(called: Bool = false, more: Bool = false) {
        (self.called, doubted, keyed) = (called, false, false)
        fading?.cancel()
        dozing?.cancel()
        park()
        cut = mouth.busy ? mouth.said(since: mouth.quiet - 3) : nil
        answered = asking
        voice.pause = Voice.short
        quieten()
        drawn = false
        acting = false
        prefix = ""
        finger.forget()
        sure = false
        guessed = false
        if !more { (early, led) = ([], nil) }
        shared = isShared
        engine.event("listen", lately.merging(["more": more]) { $1 })
        (voice.eager, voice.close) = (true, false)
        mood = .listening
        phase = .listening
        watch.mode = .escape
        engine.event("start")
        session?.wake()
        eyes.wake(front)
        if trial == nil { Task { await eyes.prepare() } }
    }

    /// Waits for the person to speak.
    private func wait(for hint: String) {
        waiting = (Date(), hint)
        (words, hinting) = (hint, true)
        guard trial == nil else { return }
        voice.start(names: ["Fastdive"] + names)
        if voice.open { voice.begin() }
    }

    /// Stops speaking. The words stay on the screen.
    private func quieten() {
        closing = nil
        mouth.hush()
    }

    /// Whether the words that are being said now are meant for it.
    private func meant(_ text: String) -> Bool {
        if Name.request(in: text) != nil { return true }
        if formal { return false }
        // People talk while it works, to each other and to themselves. None of that is for it, but
        // for the rest of a sentence that it took for a whole one.
        if busy { return more && !isShared }
        if !ink.isEmpty, Name.wipes(text) || !isShared && [.drawing, .copy].contains(Name.wish(text)) { return true }
        // People also talk about what they see.
        if guide != nil { return Name.asks(text) && !isShared }
        // Anything goes while the two are talking, unless others can be heard too. Else it has to
        // sound like a request, and to come from the person and not from a call or a film.
        if mouth.busy || voice.began < talking { return !isShared || Name.asks(text) }
        return Name.asks(text) && !isShared
    }

    /// The person goes on right after a pause, before anything has happened.
    private var more: Bool { !begun && voice.began.timeIntervalSince(asked.at) < 1.2 }

    /// The words of the person, without its own that the microphone caught just before them.
    private func theirs(_ text: String) -> String {
        let said = Talk.theirs(text, own: mouth.said(since: voice.began - 0.5, like: text))
        // "The first one, or the second one?" gets its own words as the answer.
        // Not while a question waits, or its own words could say yes.
        if said.isEmpty, question == nil, asking || answered, voiced > 0.5 { return text }
        // While it speaks over a film, it cannot be sure of more than a call for quiet.
        return mouth.busy && !mouth.held && !Talk.isHush(said) ? "" : said
    }

    /// How long the other voice went on after its own was silent.
    private var voiced: Double { voice.sounded.timeIntervalSince(max(mouth.quiet, voice.began)) }

    /// It is at the end of a question, so a "yes" is an answer already.
    private var asking: Bool { closing != nil && words.hasSuffix("?") && mouth.left < 1.5 }

    private func heard(_ all: String) {
        let text = theirs(all)
        if let scribe { return scribe.hears(text) }
        if text.isEmpty || (phase != .listening && Talk.nod(text) == .hum) { return }
        // `ended` weighs it, because "not" can go on in many ways.
        if warning != nil, phase != .listening, Talk.isLater(text) { return }
        // An answer counts only as a whole, so `ended` weighs it.
        if question != nil, phase != .listening { return }
        // It works for somebody else, so what is said at the Mac is for it only with its name.
        if caller != nil, Name.request(in: text) == nil { return }
        if busy, let request = Name.request(in: text), Name.objection(in: request) == .stop {
            voice.drop()
            return stop()
        }
        // "Stop" may be the start of "stop by the shop", so without the name it has to be all there is.
        if busy, phase != .listening { voice.pause = Name.objection(in: text) == .stop ? Voice.shorter : Voice.short }
        // While it speaks, "okay" means "go on", and a single word may be the end of something else.
        if mouth.busy, !asking, Name.request(in: text) == nil, Talk.nod(text) != .none || !text.contains(" ") { return }
        if phase != .listening {
            guard ready, meant(text) else { return }
            let before = busy && more && Name.request(in: text) == nil && Name.objection(in: text) == .none ? asked.text + " " : ""
            let doubted = before.isEmpty && !mouth.busy && voice.began >= talking
            if busy { pause() }
            let pointed = finger
            attend(more: !before.isEmpty)
            self.doubted = doubted
            prefix = before
            // The rest of a sentence is one request with its start.
            if !before.isEmpty { (paused, finger) = (false, pointed) }
        }
        if Name.request(in: text) != nil { called = true }
        let said = prefix + (Name.request(in: text) ?? text)
        if letters(said) != enough { voice.pause = Voice.short }
        (words, hinting) = said.isEmpty ? ("I’m listening", true) : (said, false)
        point(said)
        engine.event("heard", ["text": said, "early": mayStart])
    }

    /// Whether its first steps can run while the person still speaks. The words are certainly for it, and
    /// from the person and not from a call or a film. Nobody wants to be shown it, or asked before it.
    private var mayStart: Bool {
        guard called || !formal && !doubted, caller == nil, guide == nil, !show, !careful else { return false }
        // They spoke while it did, so the first words can still be its own.
        return (cut == nil || voiced > 0.5) && !shared
    }

    /// The sound of somebody who still speaks, read once more. At a silence it is `still`, and the words
    /// are certain. They are better than the live ones, and mostly sooner.
    private func read(_ all: String, still: Bool = false) {
        guard phase == .listening, scribe == nil, !mouth.busy else { return }
        let text = theirs(all)
        guard !text.isEmpty else { return }
        // In the middle of speech, half a word can sound like the name.
        if still, Name.request(in: text) != nil { called = true }
        let said = prefix + (Name.request(in: text) ?? text)
        if still, !said.isEmpty { (words, hinting) = (said, false) }
        engine.event("heard", ["text": said, "early": mayStart, "read": true, "still": still])
    }

    /// These may be all the words, so Claude starts on them. Nothing of it shows before that is
    /// certain. A wrong start costs almost as much as a request, so there is only one, and none
    /// with Google, which counts requests by the minute.
    private func guess(_ all: String) {
        guard phase == .listening, !mouth.busy, !guessed else { return }
        let text = theirs(all)
        let said = prefix + (Name.request(in: text) ?? text)
        if doubted, !called, !meant(said) { return }
        guard said.contains(" "), !Talk.isUnfinished(said), Talk.nod(said) == .none, !Talk.isHush(said) else { return }
        enough = letters(said)
        engine.event("guess", request(said).merging(["plain": brain == .gemini]) { $1 })
    }

    /// The live words and the second reading differ in commas and capitals.
    private func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// Keeps where the pointer is when a word comes up that points, such as "this".
    private func point(_ text: String) {
        finger.hears(text, at: trial.map { $0.pointer } ?? Finger.now, in: place)
    }

    /// The app that they point in.
    private var place: pid_t { trial == nil ? front?.processIdentifier ?? 0 : 0 }

    /// Where they point, for the first look of a request. Somebody elsewhere points at nothing here, and neither does a routine.
    private func points(for c: Command) -> [Finger.Point]? {
        c.here == true && caller == nil ? finger.places(in: place) : nil
    }

    private func request(_ text: String) -> [String: Any] {
        if caller == nil { point(text) }
        // What ran already counts only for the words that are being said.
        let since: [String: Any] = led.map { ["since": Int(max(Date().timeIntervalSince($0), 0) * 1000)] } ?? [:]
        // Who is elsewhere cannot see what it would show.
        return ["text": text, "open": !called && caller == nil, "show": show && caller == nil, "careful": careful, "cut": cut ?? "", "now": Self.clock.string(from: Date())]
            .merging(["points": Finger.refers(text)]) { $1 }.merging(since) { $1 }.merging(lately) { $1 }
    }

    /// What it takes to know what "undo that" is about.
    private var lately: [String: Any] {
        ["who": remote ? caller?.who ?? "" : "", "untouched": untouched, "stepped": stepped.at.timeIntervalSinceReferenceDate, "clock": Date().timeIntervalSinceReferenceDate]
    }

    /// Whether the person has pressed no key and no button since its last step. "Undo that" can mean their own work then.
    private var untouched: Bool {
        if let trial { return !trial.touched }
        let since = Date().timeIntervalSince(stepped.at) - 0.15
        let still = { (kind: CGEventType) in CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: kind) >= since }
        // The shortcut to talk is a key too.
        let quiet = still(.keyDown) || (keyed && Self.keys &- stepped.keys < 2)
        return quiet && still(.leftMouseDown) && still(.rightMouseDown) && still(.otherMouseDown)
    }

    private static var keys: UInt32 { CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown) }

    /// The time as Claude reads it.
    private static let clock = {
        let clock = DateFormatter()
        (clock.locale, clock.dateFormat) = (Locale(identifier: "en_US_POSIX"), "EEEE, yyyy-MM-dd, HH:mm")
        return clock
    }()

    private func ended(_ all: String) {
        voice.pause = Voice.short
        if let scribe {
            voice.pause = Self.beat
            return scribe.takes(theirs(all))
        }
        if let guide, !busy, caller == nil, case let said = theirs(all), !said.isEmpty, guide.hears(said) {
            mouth.held = false
            return phase == .listening ? leave() : ()
        }
        if question != nil, phase != .listening { return weigh(all) }
        if warning != nil, phase != .listening, !formal, !isShared, Talk.isLater(theirs(all)) { return warned(false) }
        if mouth.busy, !interrupted(by: all) { return }
        let text = theirs(all)
        // The last words can come only now, when the recognizer is told to finish.
        if !text.isEmpty { heard(all) }
        guard phase == .listening else {
            mouth.held = false
            if busy, !formal, !remote || Name.request(in: text) != nil, Name.objection(in: text) == .stop { return stop() }
            if busy, !formal, let on = Talk.focus(text) { return focus(on) }
            if busy, !formal, !isShared, caller == nil, asides.contains(where: { $0(text) }) { return }
            return teach(text)
        }
        let request = Name.request(in: text)
        let said = prefix + (request ?? text)
        let empty = said.trimmingCharacters(in: .whitespaces).isEmpty || Talk.nod(said) == .hum
        // Only "wait", or "no": it waits for the rest.
        let paused = Name.objection(in: said) == .correction && said.split(separator: " ").count < 3
        if let on = Talk.focus(said) {
            leave()
            focus(on)
        } else if doubted, !called, !empty, !meant(said) {
            leave()
            teach(said)
        } else if cut != nil, Talk.isHush(said) {
            leave()
        } else if !text.isEmpty, !sure, Talk.isUnfinished(said) {
            // The person only takes a breath. Without more words, this will have to do.
            prefix = said.trimmingCharacters(in: .punctuationCharacters) + " "
            voice.begin(patience: 1.2)
        } else if !empty, !paused {
            send(said)
        } else if request != nil || paused {
            wait(for: "I’m listening")
        } else if Date().timeIntervalSince(waiting.since) < 7 {
            // That was a cough, or a door.
            voice.begin()
        } else {
            leave()
        }
    }

    /// Somebody spoke while it did. Whether they want to say something, or only want it quiet.
    /// Else it goes on where it was.
    private func interrupted(by text: String) -> Bool {
        let said = theirs(text)
        // "Stop" is often heard as "so" or "top", so one odd word in the middle of its own means it too.
        let odd = mouth.held && !asking && !said.isEmpty && !said.contains(" ") && Talk.nod(said) == .none
        let hush = (Talk.isHush(said) || odd) && (voiced > 0.05 || !mouth.held)
        if hush, busy, !formal || Name.request(in: said) != nil {
            stop()
        } else if hush || (mouth.held && said.isEmpty && voiced > 0.12 && !clicked) {
            // A short "stop" can get lost in its own voice, so a voice without words counts as one.
            let rest = closing
            quieten()
            rest?()
        } else if mouth.held, voiced > 0.05, !said.isEmpty, asking || Talk.nod(said) == .none, !busy && !formal || Name.request(in: said) != nil {
            return true
        } else {
            if mouth.held, voiced <= 0.05 { voice.echo.mistaken() }
            mouth.held = false
        }
        return false
    }

    /// The keyboard or the mouse made a noise since somebody seemed to speak.
    private var clicked: Bool {
        let since = Date().timeIntervalSince(voice.began) + 0.3
        return [CGEventType.keyDown, .leftMouseDown].contains { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < since }
    }

    /// Tells people how to call it, when they talk to it and forget the name. In focus mode only new people
    /// need that. Else it is once after each answer: the person goes on, and it would only seem to be dead.
    private func teach(_ text: String) {
        guard phase == .idle, trial != nil || voice.open, guide == nil, text.split(separator: " ").count > 1 else { return }
        if formal {
            let told = UserDefaults.standard.integer(forKey: "told")
            guard told < 3 else { return }
            UserDefaults.standard.set(told + 1, forKey: "told")
        } else {
            guard let last, Date().timeIntervalSince(last) < 180, !isShared else { return }
            self.last = nil
        }
        (words, hinting) = (formal ? "Say “Fastdive” first" : "If that was for me, say “Fastdive” first", false)
        fade(after: 3)
    }

    /// Goes back to its corner, or away.
    private func leave() {
        dismiss()
        fading?.cancel()
        quieten()
        // Somebody may just begin to answer.
        if phase == .listening { voice.drop() }
        if phase == .listening { engine.event("stop", ["talk": paused]) }
        // The one that is still under way tells of all of them.
        if !early.isEmpty, led != .distantFuture { tell(of: words) }
        (guessed, led) = (false, nil)
        (voice.eager, voice.close) = (false, false)
        watch.mode = quiet
        mood = .calm
        words = ""
        drawn = false
        acting = false
        phase = .idle
        rest()
        tend()
        // It was called and heard nothing, so it goes on with what it was at.
        if paused { return goOn() }
        onFree?()
        next()
        // The ear stays open for as long as the two are talking.
        let left = talking.timeIntervalSinceNow
        if !always, left > 0 {
            Task {
                try? await Task.sleep(for: .seconds(left))
                tend()
            }
        }
    }

    // MARK: Dictation

    /// A silence of this many seconds ends a piece of dictation. The words have to be there soon.
    private static let beat = 0.38

    /// Gives all that is said to `scribe`, until somebody ends that.
    func follow(_ scribe: Scribe, hint: String) {
        fading?.cancel()
        dozing?.cancel()
        quieten()
        // "Undo that" means these words from now on, and no step before them.
        engine.event("dictated")
        if trial == nil, !voice.open { voice.start(names: ["Fastdive"] + names) }
        (voice.eager, voice.pause) = (true, Self.beat)
        // The person can type in between. Only Escape ends it.
        watch.mode = .escape
        (self.scribe, caret) = (scribe, nil)
        (busy, acting, drawn) = (false, true, false)
        (words, hinting) = (hint, true)
        mood = .working
        phase = .working
    }

    /// Shows what is not certain yet, beside the place where it is written.
    func shows(_ text: String, at place: CGRect?) {
        guard scribe != nil else { return }
        if words != text { (words, hinting) = (text, true) }
        if caret != place { caret = place }
    }

    /// Words that may be said now, and that dictionaries do not know.
    func expects(_ rare: [String]) {
        if trial == nil, voice.open { voice.start(names: ["Fastdive"] + rare + names) }
    }

    /// The scribe is done. What is said after that is for nobody.
    func unfollow(_ text: String, ok: Bool) {
        guard scribe != nil else { return }
        (scribe, caret) = (nil, nil)
        voice.eager = false
        // The rest of a sentence that was dictated is no request.
        voice.drop()
        end(text, ok ? .calm : .sorry)
        talking = .distantPast
    }

    private func dismiss() {
        guard let last = scribe else { return }
        (scribe, caret) = (nil, nil)
        voice.drop()
        note(.done("", ok: true))
        last.stops()
    }

    /// Does what somebody said after its name, also in the middle of a dictation.
    func obey(_ text: String) {
        dismiss()
        if busy { pause() }
        attend(called: true)
        if let on = Talk.focus(text) {
            leave()
            focus(on)
        } else if text.isEmpty {
            wait(for: "I’m listening")
        } else {
            send(text)
        }
    }

    /// What somebody asked for last, in their own words.
    var wish: String { asked.text }
    /// Nothing that somebody asked for is still to do or to say.
    var isDone: Bool { !busy && !paused && question == nil && phase != .listening && !mouth.busy }
    /// When the person last pressed a key or a button.
    var touched: Date { watch.touched }
    /// Another app listens to the microphone.
    var isInCall: Bool { trial?.call ?? Room.isInCall }

    // MARK: Somebody elsewhere

    /// Whether it can take a request from elsewhere now. An open ear that has heard nothing yet can wait.
    var free: Bool { caller == nil && !busy && (phase == .idle || (phase == .listening && hinting)) }
    /// It hears words at the Mac, and nobody knows yet whether they are for it.
    var hearing: Bool { caller == nil && !busy && phase == .listening }

    /// Somebody just called, so a request is about to come.
    func expect() {
        guard link == .ready || link == .starting else { return }
        dozing?.cancel()
        engine.event("start")
        session?.wake()
        eyes.wake(front)
        if phase == .idle { rest() }
    }

    /// Does what somebody asks from elsewhere. The answer is why it cannot, if so.
    func take(_ text: String, from caller: Caller) -> String? {
        guard link == .ready || link == .starting else { return "Fastdive on your Mac is not connected to \(brain.name). Open its Control Panel there." }
        guard trial != nil || Rights.hands && Rights.eyes else { return "Fastdive needs its permissions first. Open its Control Panel on your Mac." }
        guard !locked else { return "Your Mac is locked, so I can’t do anything on it. Unlock it and ask me again." }
        fading?.cancel()
        dozing?.cancel()
        quieten()
        drawn = false
        cut = nil
        self.caller = caller
        if phase == .listening { leave() }
        engine.event("start")
        session?.wake()
        if trial == nil { eyes.wake(front) }
        Task {
            if asleep { await Awake.wake() }
            if trial == nil { await eyes.prepare() }
            guard self.caller === caller else { return }
            // Somebody at the Mac was quicker.
            guard !busy, phase == .idle else { return release("Somebody is talking to Fastdive at your Mac. Ask me again in a minute.") }
            park()
            send(text)
        }
        return nil
    }

    /// Somebody else takes over the answer, because a call is over.
    func pass(from old: Caller, to new: Caller) {
        guard caller === old else { return }
        caller = new
        if let question { new.asks(question.title, question.detail, grave: question.grave) }
    }

    /// Ends the request of a caller with these words.
    private func release(_ text: String) {
        guard let caller else { return }
        self.caller = nil
        caller.ends(text)
    }

    private func send(_ text: String) {
        (busy, begun, acting) = (true, false, false)
        aim = ""
        asked = (text, Date())
        prefix = ""
        note(.asked(text, remote: remote))
        report()
        mood = .thinking
        phase = .working
        if NSApp?.isActive == true { front?.activate() }
        taken = caller == nil && takers.contains { $0(text) }
        if taken {
            // The engine may have begun to think about it.
            engine.event("stop", ["talk": paused])
            (guessed, led) = (false, nil)
            if busy, words.isEmpty { end("", .happy) }
            return
        }
        if speaks { mouth.open() }
        guessed = false
        paused = false
        (voice.eager, voice.close) = (false, false)
        engine.event("ask", request(text))
    }

    /// Tells what ran while the person still spoke, once there is a request that it belongs to.
    private func report() {
        for (step, app, why) in early {
            latest = step
            note(.step(step.label ?? "", app: app, why: why))
        }
        early = []
    }

    /// The person left in the middle of a sentence, and some of it was done already.
    private func tell(of words: String) {
        // Somebody else asks for something now, and this is no part of it.
        guard caller == nil else { return early = [] }
        note(.asked(words, remote: false))
        report()
        note(.done("Stopped.", ok: true))
    }

    /// Lets the work rest while the person speaks. The engine keeps it, and goes on with it later.
    private func pause() {
        busy = false
        if caller == nil {
            paused = true
            engine.event("stop", ["talk": true])
        } else {
            engine.event("stop")
            release("Somebody at your Mac asked me for something else, so I stopped.")
        }
    }

    /// Goes on with the work that the person spoke into.
    private func goOn() {
        paused = false
        (busy, begun, acting) = (true, true, false)
        mood = .thinking
        phase = .working
        engine.event("resume")
    }

    /// Words of a taker on the screen and aloud, which end the request.
    func finish(_ text: String, ok: Bool = true) {
        guard busy else { return announce(text) }
        if speaks, !text.isEmpty { mouth.say(text) }
        end(text, ok ? .happy : .sorry)
    }

    /// Focus mode on or off, with a word about it. Work goes on.
    func focus(_ on: Bool) {
        formal = on
        mention(on ? "Focus mode. I only listen when you say Fastdive." : "Okay, I’m listening again.")
    }

    /// Says something about itself, and goes on with the work.
    func mention(_ text: String) {
        guard busy else { return announce(text) }
        if speaks, !mouth.busy { mouth.say(text) }
        if !acting { (words, hinting) = (text, false) }
    }

    /// Thinks with something else, because the person at the Mac said so. That ends all other work, and
    /// these words are the answer.
    func think(with new: Brain, saying text: String) {
        note(.done(text, ok: true))
        busy = false
        brain = new
        announce(text)
    }

    /// Before the app quits: no key and no button stays down.
    func letGo() { hands.letGo() }

    func stop() {
        paused = false
        let working = busy
        quieten()
        engine.event("stop")
        if busy, taken { end("Stopped.", .calm) }
        // A caller's request may not have begun yet.
        if !working { release("Stopped.") }
        if !working, phase == .working { leave() }
    }

    /// Whether to say things aloud. In a call others would hear it.
    private var speaks: Bool { trial == nil && !remote && aloud && Room.isAudible && !Room.isInCall }

    /// Wipes the drawings. The engine tells Claude, who cannot see it.
    func wipe() {
        guard !ink.isEmpty else { return }
        ink.wipe()
        engine.event("wiped")
        if phase == .idle { watch.mode = quiet }
    }

    /// Escape wipes the drawings, so it counts for as long as there are any.
    private var quiet: Watch.Mode { (ink.isEmpty || !ink.ties.seen) && guide == nil ? .off : .escape }

    func setUp() {
        if phase == .listening { leave() }
        onSetup?()
    }

    /// Without a way, the answer comes from whoever asked for the work.
    func reply(_ yes: Bool, by how: Question.How? = nil) {
        guard var q = question else { return }
        q.how = how ?? (caller == nil ? .click : .text)
        if q.outside { return answer(yes, by: q.how) }
        question = nil
        note(.answered(q, yes))
        quieten()
        watch.mode = .takeover
        engine.event("answer", ["n": q.n, "yes": yes])
    }

    // MARK: Questions

    /// So many seconds a question that took the place of another one takes no yes.
    private static let margin = 0.9

    /// A click on one of its buttons. A second click can come when the next question is there already.
    func click(_ yes: Bool, on q: Question) {
        guard question?.n == q.n, question?.outside == q.outside, !yes || Date() > questioned else { return }
        reply(yes, by: .click)
    }

    /// Puts a question on the screen, reads it aloud, and opens the ear for the answer.
    private func put(_ q: Question, aloud: String) {
        var q = q
        q.named = formal || isShared || remote
        // Right after another question, a yes can still be meant for that one.
        questioned = Date() + (Date().timeIntervalSince(left) < 1 ? Self.margin : 0)
        question = q
        watch.mode = .escape
        guard !remote else { return }
        if trial == nil, hearsYes, Voice.allowed, !voice.open, !away { voice.start(names: ["Fastdive"] + names) }
        if speaks { mouth.say(aloud) }
    }

    /// Weighs what somebody said while a question waits. A yes has to be all that was said, and to
    /// begin after the question. With other people in the room it needs the name too.
    private func weigh(_ all: String) {
        guard let q = question else { return }
        let text = theirs(all)
        let request = Name.request(in: text)
        if remote, request == nil { return mouth.held = false }
        let said = request ?? text
        let answer = Talk.answer(said, grave: q.grave)
        if request != nil || !(formal || isShared), answer == .no || answer == .yes && voice.began > questioned {
            if answer == .no || hearsYes {
                quieten()
                return reply(answer == .yes, by: .voice)
            }
        }
        mouth.held = false
        guard let request, !request.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let on = Talk.focus(request) {
            formal = on
            question?.named = on
        } else if answer == .other {
            // They want something else first, such as to know more about it.
            if busy { pause() } else { park() }
            question = nil
            attend(called: true)
            send(request)
        }
    }

    /// Asks the person a yes or no question for another part of the app, as soon as nothing else is
    /// going on. The answer is nil when nobody gave one.
    func ask(_ ask: Ask) async -> Bool? {
        count += 1
        let id = count
        return await withTaskCancellationHandler {
            await withCheckedContinuation { then in
                asks.append((id, ask, Date() + ask.patience, { then.resume(returning: $0) }))
                next()
                onAsk?()
                Task {
                    // `hold` can give it more time.
                    while let left = asks.first(where: { $0.id == id })?.until.timeIntervalSinceNow, left > 0 { try? await Task.sleep(for: .seconds(left)) }
                    drop(id)
                }
            }
        } onCancel: {
            Task { @MainActor in self.drop(id) }
        }
    }

    /// How many questions of other parts wait, with the one on the screen.
    var open: Int { asks.count }

    /// All that waits for a yes or a no: its own question, and those of other parts in turn.
    var unanswered: [Question] {
        (question.map { $0.outside ? [] : [$0] } ?? []) + asks.map { Self.question($0.id, $0.ask) }
    }

    /// Gives a question of another part at least so many seconds from now, because the person is
    /// asked elsewhere too. Without an answer it still ends with none.
    func hold(_ q: Question, for seconds: Double) {
        guard q.outside, let i = asks.firstIndex(where: { $0.id == q.n }) else { return }
        asks[i].until = max(asks[i].until, Date() + seconds)
    }

    /// An answer from elsewhere. It counts for exactly this question, on the screen or not, and for
    /// no other when this one is over. After its own question, the caller hears how it goes on.
    func reply(_ yes: Bool, to q: Question, from caller: Caller) -> Bool {
        if q.outside {
            if question?.outside == true, question?.n == q.n {
                answer(yes, by: .text)
                return true
            }
            guard let i = asks.firstIndex(where: { $0.id == q.n }) else { return false }
            var q = q
            q.how = .text
            note(.answered(q, yes))
            asks.remove(at: i).reply(yes)
            return true
        }
        guard let now = question, !now.outside, now.n == q.n else { return false }
        if self.caller == nil { self.caller = caller }
        reply(yes)
        return true
    }

    private static func question(_ id: Int, _ ask: Ask) -> Question {
        Question(n: id, title: ask.title, detail: ask.detail, about: ask.about, grave: ask.grave, who: ask.who, outside: true)
    }

    private func drop(_ id: Int) {
        guard let i = asks.firstIndex(where: { $0.id == id }) else { return }
        if question?.outside == true, question?.n == id { return answer(nil) }
        asks.remove(at: i).reply(nil)
    }

    /// Answers the question of another part that is on the screen.
    private func answer(_ yes: Bool?, by how: Question.How? = nil) {
        guard var q = question, q.outside, let i = asks.firstIndex(where: { $0.id == q.n }) else { return }
        question = nil
        q.how = how
        note(.answered(q, yes))
        quieten()
        watch.mode = quiet
        mood = .calm
        let ask = asks.remove(at: i)
        tend()
        ask.reply(yes)
        next()
    }

    /// Takes a question of another part off the screen, to ask it again later.
    private func park() {
        guard question?.outside == true else { return }
        question = nil
    }

    /// Shows the next question of another part, or tells what is new.
    private func next() {
        guard phase == .idle, !busy, question == nil, warning == nil else { return }
        if let (id, ask, _, _) = asks.first {
            fading?.cancel()
            words = ""
            mood = .asking
            let q = Self.question(id, ask)
            put(q, aloud: ask.aloud.isEmpty ? Self.spoken(q) : ask.aloud)
        } else if !news.isEmpty, guide == nil {
            announce(news.removeFirst())
        }
    }

    /// A question as somebody says it: what it is, what the step itself says, and what it seems to do.
    private static func spoken(_ q: Question) -> String {
        let (start, isCut) = q.start(240)
        return [q.title, start.isEmpty ? "" : "\(start).", isCut ? "There is more of it. Look at the card first." : "", q.reading.isEmpty ? "" : "\(q.reading)."].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Tells the person something that they did not ask for, when nothing else is going on.
    func announce(_ text: String) {
        guard still, !busy, question == nil, warning == nil, !mouth.busy, !text.isEmpty else {
            if !text.isEmpty { news.append(text) }
            return
        }
        (words, hinting, mood) = (text, false, .happy)
        onPhase?(phase)
        if speaks { mouth.say(text) }
        fading?.cancel()
        fading = Task {
            try? await Task.sleep(for: .seconds(min(max(2.5, Double(text.count) * 0.065 + 1.5), 20)))
            while !Task.isCancelled, mouth.busy { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled, phase == .idle else { return }
            (words, mood) = ("", question == nil ? .calm : mood)
            onPhase?(phase)
            next()
        }
    }

    // MARK: A performance

    /// Gives the screen to a part that performs, if nothing else is going on.
    func perform(_ new: Guide) -> Bool {
        // An ear that has heard nothing yet makes room, and so does a request that ended without a word.
        if !busy, question == nil, phase == .listening && hinting || phase == .working && words.isEmpty { leave() }
        guard ready, caller == nil, phase == .idle, !busy, question == nil, warning == nil else { return false }
        wanted = false
        fading?.cancel()
        quieten()
        (guide, words, mood) = (new, "", .calm)
        watch.mode = quiet
        onPhase?(phase)
        return true
    }

    /// The one that performs shows some words, which stay until the next ones, and says something
    /// aloud. The answer is whether that can be heard.
    @discardableResult
    func tell(_ text: String, _ mood: Face.Mood, aloud: String? = nil) -> Bool {
        guard guide != nil, caller == nil, phase == .idle, !busy, question == nil else { return false }
        quieten()
        (words, hinting, self.mood) = (text, false, mood)
        guard let aloud, speaks else { return false }
        mouth.say(aloud)
        return true
    }

    /// It still has something to say, and whether some of the last words were not heard.
    var talks: Bool { mouth.busy }
    var missed: Bool { mouth.narrator.missed }

    /// The performance is over. If a request ended it, that goes on.
    func bow() {
        guide = nil
        if phase == .idle, !busy, question == nil { leave() }
    }

    /// Tells the person what starts by itself in a moment. They can put it off with "not now" or
    /// Escape, and then the answer is false. It is nil when something else came up.
    func warn(_ text: String, for seconds: Double) async -> Bool? {
        guard still, !busy, question == nil, warning == nil, !mouth.busy else { return nil }
        fading?.cancel()
        let how = trial == nil && !voice.open ? "Press Escape to wait." : formal || isShared ? "Say “Fastdive, not now” to wait." : "Say “not now” to wait."
        (words, hinting, mood) = ("\(text) \(how)", false, .asking)
        watch.mode = .escape
        onPhase?(phase)
        if speaks { mouth.say(words) }
        count += 1
        let id = count
        return await withCheckedContinuation { then in
            warning = (id, { then.resume(returning: $0) })
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                while warning?.id == id, mouth.busy { try? await Task.sleep(for: .milliseconds(200)) }
                if warning?.id == id { warned(true) }
            }
        }
    }

    private func warned(_ go: Bool?) {
        guard let (_, reply) = warning else { return }
        warning = nil
        words = ""
        if go != nil {
            quieten()
            mood = .calm
            watch.mode = quiet
            onPhase?(phase)
        }
        reply(go)
        if go == false { next() }
    }

    // MARK: The engine

    private func run(_ c: Command) {
        switch c.do {
        case "spawn":
            guard let means else { return }
            let new = trial ?? brain.session(with: means) { [unowned self] in
                link = .signedOut
                if phase != .idle { setUp() }
                // Only a new session knows about a new sign-in.
                DispatchQueue.main.async { [unowned self] in engine.event("rest") }
            }
            new.onLine = { [unowned self] in engine.line($0) }
            new.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
            session = new
            new.start(arguments: c.args ?? [], environment: c.env ?? [:])
        case "kill":
            session?.stop()
        case "ready":
            link = .ready
            hide = c.hide
        case "offline":
            link = .offline(c.why ?? "")
            if phase == .working { end("\(brain.name) does not start. Open the Control Panel in the menu.", .sorry) }
        case "signin":
            link = .signedOut
            if caller != nil { end("\(brain.name) on your Mac is signed out. Open Fastdive’s Control Panel there.", .sorry) }
            onSetup?()
        case "begin":
            aim = ""
            ink.wipe(points: true)
            watch.mode = c.show == true ? .escape : .takeover
        case "guessing":
            guessed = true
        case "closely":
            voice.close = c.ok == true
        case "enough":
            // If nothing was started, there may still be a guess when the person goes on.
            guessed = c.held == true
            voice.pause = Voice.shorter
        case "mood":
            mood = Self.moods[c.mood ?? ""] ?? .calm
        case "say":
            (words, hinting) = (shown(c.text ?? ""), false)
        case "then":
            aim = shown(c.text ?? "")
            (words, hinting) = (aim, false)
        case "speak":
            if let caller {
                caller.says(c.text ?? "")
                break
            }
            guard speaks, let text = c.text else { break }
            // It does not talk over somebody.
            if voice.live, !mouth.busy, !isShared {
                mouth.say(text)
                mouth.held = true
            } else {
                mouth.say(text)
            }
        case "see":
            if let trial {
                trial.pointed = points(for: c)
                return engine.event("screen", trial.screen.merging(["n": c.n ?? 0]) { $1 })
            }
            see(c)
        case "peek":
            if let trial { return engine.event("peeked", trial.other.merging(["n": c.n ?? 0]) { $1 }, picture: Data("other".utf8)) }
            let app = front
            Task.detached(priority: .userInitiated) { [eyes, engine] in
                let sight = await eyes.peek(at: c.screen ?? 0, app: app, hide: c.hide ?? [], part: Self.part(c))
                await MainActor.run { engine.event("peeked", sight.fields.merging(["n": c.n ?? 0]) { $1 }, picture: sight.picture) }
            }
        case "where":
            let app = front
            let n = c.n ?? 0
            if let trial { return engine.event("here", trial.here(c.node).merging(["n": n]) { $1 }) }
            let end = eyes.end(at: c.end)
            Task.detached(priority: .userInitiated) { [eyes, engine] in
                let here = eyes.here(app: app, node: c.node, point: c.point, end: end, site: c.site == true)
                await MainActor.run { engine.event("here", here.merging(["n": n]) { $1 }) }
            }
        case "step":
            step(c)
        case "refused":
            latest = nil
            note(.step(c.label ?? "", app: front?.localizedName ?? "", why: c.why ?? ""))
        case "ask":
            let (title, detail, about, grave) = (c.title ?? "", c.detail ?? "", c.about ?? "", c.grave ?? false)
            let q = Question(n: c.n ?? 0, title: title, detail: detail, about: about, grave: grave)
            put(q, aloud: Self.spoken(q))
            caller?.asks(title, [detail, q.reading].filter { !$0.isEmpty }.joined(separator: "\n"), grave: grave)
        case "tool":
            let n = c.n ?? 0
            Task {
                let done = await tools[c.name ?? ""]?(Data((c.text ?? "{}").utf8)) ?? (ok: false, text: "This part of Fastdive is not there.")
                engine.event("tool", ["n": n, "ok": done.ok, "text": done.text])
            }
        case "draw":
            (drawn, begun) = (true, true)
            words = ""
            watch.mode = .escape
            ink.add(c, on: eyes.display)
        case "wipe":
            ink.wipe(points: c.points ?? false)
        case "lesson":
            watch.mode = .lesson
        case "halt":
            hands.halt()
            question = nil
            ink.stop()
        case "stopped":
            ink.stop()
            if busy { end("Stopped.", .calm) }
        case "done":
            end(c.text ?? "", c.ok == true ? .happy : .sorry)
        case "aside":
            overheard()
        default:
            break
        }
    }

    private static let moods: [String: Face.Mood] = [
        "listening": .listening, "thinking": .thinking, "working": .working, "asking": .asking, "happy": .happy, "sorry": .sorry,
    ]

    private nonisolated static func part(_ c: Command) -> CGRect? {
        c.part.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    }

    private func see(_ c: Command) {
        let app = front, points = points(for: c)
        let part = Self.part(c)
        Task.detached(priority: .userInitiated) { [eyes, engine, ink] in
            let sight = await eyes.see(app: app, settle: c.settle ?? 0, hide: c.hide ?? [], part: part, points: points, bare: c.bare == true)
            await MainActor.run { engine.event("screen", sight.fields.merging(["n": c.n ?? 0]) { $1 }, picture: sight.picture) }
            // The pen needs to know what it writes on, and Claude does not wait for that.
            guard part == nil, c.bare != true else { return }
            let ground = sight.picture.flatMap { Ground($0, width: eyes.display.width) }
            await MainActor.run { ink.ground = ground }
        }
    }

    private func step(_ c: Command) {
        // The person still speaks, so what they see are their own words, and their hands stay free.
        let first = phase == .listening
        if first {
            led = .distantFuture
        } else {
            (acting, begun) = (true, true)
            watch.mode = .takeover
            words = aim.isEmpty ? c.label ?? "" : aim
        }
        let app = front, turn = hands.now, said = words
        Task {
            watch.moving = true
            let why = if let trial { await trial.run(c) } else { await hands.run(c, on: eyes.display, front: app, turn: turn) }
            watch.moving = false
            if c.point != nil || c.verb == "scroll" { finger.left = trial.map { $0.pointer } ?? Finger.place }
            stepped = (Date(), Self.keys)
            if first, led != nil { led = Date() }
            if first, phase != .working {
                early.append((c, app?.localizedName ?? "", why))
                // They left before it was done.
                if phase != .listening { tell(of: said) }
            } else {
                latest = c
                note(.step(c.label ?? "", app: app?.localizedName ?? "", why: why))
            }
            if why == nil { await hands.rest(turn: turn) }
            engine.event("step", ["n": c.n ?? 0, "ok": why == nil, "why": why ?? ""])
        }
    }

    /// Claude's words in the letters that the person uses.
    func shown(_ text: String) -> String { Talk.shown(text, to: asked.text) }

    /// Shows the last words, and is ready for more once they are said.
    private func end(_ text: String, _ mood: Face.Mood) {
        busy = false
        note(.done(text, ok: mood != .sorry))
        question = nil
        self.mood = mood
        (words, hinting) = (shown(text), false)
        if caller != nil {
            // Nobody at the Mac asked, so nobody there will answer.
            watch.mode = quiet
            talking = .distantPast
            if remote { fade(after: 1.5) } else { leave() }
            return release(text.isEmpty ? "Done." : text)
        }
        guard mouth.busy else { return settle(text) }
        // The person can go on with their work while it speaks. Escape makes it quiet.
        watch.mode = .escape
        closing = { [unowned self] in settle(text, heard: !mouth.narrator.missed) }
    }

    /// The words were for somebody else, so it goes back to its corner without a word. People say something
    /// to others in the middle of a talk, so the first time the talk stays open for what is left of it.
    private func overheard() {
        busy = false
        if strayed { talking = .distantPast }
        strayed = true
        note(.aside)
        leave()
    }

    private func finish() {
        let rest = closing
        closing = nil
        rest?()
    }

    /// Waits for an answer to a question, or leaves after there was time to read the words. When
    /// others can be heard too, or it has to be called by its name, an answer needs the name.
    private func settle(_ text: String, heard: Bool = false) {
        watch.mode = quiet
        if mood == .happy, text.hasSuffix("?"), hears, !formal, !isShared {
            attend()
            return wait(for: text)
        }
        let reading = min(max(1.4, Double(text.count) * 0.065 + 1.2), 24)
        // The words come when the pen is done.
        let time = (heard ? 1.6 : reading) + ink.left
        // After "stop" the two are not talking any more.
        talking = mood == .calm ? .distantPast : Date() + time + 10
        (strayed, last) = (false, mood == .calm ? nil : Date())
        fade(after: time)
    }

    private func fade(after seconds: Double) {
        fading?.cancel()
        fading = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if phase == .idle {
                words = ""
                onPhase?(phase)
                next()
            } else {
                leave()
            }
        }
    }

    /// Ten quiet minutes end the session. That frees its memory, and it forgets.
    private func rest() {
        dozing?.cancel()
        dozing = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { engine.event("rest") }
        }
    }

}
