import AppKit
import FastdiveKit
import IOKit.pwr_mgt
import Observation

/// The person's own phone line at Chert. What they text to it or say in a call, Fastdive does on
/// this Mac, and the answer goes back the same way.
@MainActor
@Observable
final class Phone: Caller {
    enum State: Equatable { case off, checking, on, wrong(String) }

    private(set) var state = State.off
    /// The helper for calls, which has a setup of its own.
    let calls = Calls()

    private(set) var project = UserDefaults.standard.string(forKey: "line.project") ?? ""
    /// The person's own number. Texts from any other are not for Fastdive.
    private(set) var phone = UserDefaults.standard.string(forKey: "line.phone") ?? ""
    /// What the menu switches.
    var wanted = UserDefaults.standard.bool(forKey: "line") {
        didSet {
            UserDefaults.standard.set(wanted, forKey: "line")
            if wanted { start() } else { stop() }
        }
    }
    var ready: Bool { !project.isEmpty && !phone.isEmpty }

    private struct Job { let text: String, call: Listener? }

    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private var chert: Chert?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The line at Chert, once it is known.
    @ObservationIgnored private var line: String?
    /// The texts that were read already.
    @ObservationIgnored private var done = UserDefaults.standard.stringArray(forKey: "line.done") ?? []
    @ObservationIgnored private var jobs: [Job] = []
    /// Seconds that the first job has waited for somebody at the Mac.
    @ObservationIgnored private var waited = 0
    @ObservationIgnored private var turn: Task<Void, Never>?
    @ObservationIgnored private var talked = Date.distantPast
    /// The text that it works on, and how many answers that has had.
    @ObservationIgnored private var now = (id: "", answers: 0)
    @ObservationIgnored private var limit: Task<Void, Never>?
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var call: Call?
    /// The questions that went out by text, and which of them an answer means.
    @ObservationIgnored var letters = Letters()
    /// The question that the person on the phone has heard, if it is not from their own request.
    @ObservationIgnored private var told: Dive.Question?
    /// When the person last wrote.
    @ObservationIgnored private(set) var wrote = Date.distantPast
    @ObservationIgnored private var ringing: Task<Void, Never>?
    /// Why the last question could not be texted, or the phone not ring.
    private(set) var trouble: String?
    /// What it does, for those who ask for that by text or in a call.
    @ObservationIgnored private var doing: (request: String, step: String)?
    /// What it has done, in words, if some part of the app keeps a record. It answers "what did you do".
    @ObservationIgnored var recent: (() -> String)?
    /// Nothing can be pressed on a Mac that is locked.
    @ObservationIgnored var locked = { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    /// The person's LiveKit project, from the helper's own file.
    @ObservationIgnored var kit = { (try? String(contentsOf: Calls.folder.appending(path: ".env.local"), encoding: .utf8)).flatMap { LiveKit(settings: $0) } }
    /// Another server on this Mac, for tests.
    @ObservationIgnored private let base: URL
    /// The seconds between two looks for texts, in a test. It leaves the person's own line and calls alone.
    @ObservationIgnored private let pace: Double?

    init(_ dive: Dive, trial: (server: URL, phone: String, pace: Double)? = nil) {
        self.dive = dive
        base = trial?.server ?? ProcessInfo.processInfo.environment["FASTDIVE_CHERT"].flatMap { URL(string: $0) } ?? Chert.home
        pace = trial?.pace
        if let trial { (project, phone) = ("trial", trial.phone) }
        dive.onFree = { [weak self] in self?.next() }
        dive.onNote.append { [weak self] note in
            switch note {
            case .asked(let text, _): self?.doing = (text, "")
            case .step(let label, _, _): self?.doing?.step = label
            case .done, .aside: self?.doing = nil
            case .answered(let question, let yes): self?.letters.over(question, yes)
            }
        }
        calls.onCall = { [weak self] in self?.answer($0) }
        calls.onReady = { [weak self] in if self?.reading != nil { self?.calls.start() } }
    }

    func open() { if wanted, ready { start() } }

    /// Keeps what the person typed when it works. The answer is what is wrong, or nil.
    func connect(project: String, key: String, phone: String) async -> String? {
        let (project, key) = (project.trimmingCharacters(in: .whitespacesAndNewlines), key.trimmingCharacters(in: .whitespacesAndNewlines))
        guard Chert.fits(project: project, key: key) else { return "Copy the project ID and a key that starts with ftk_ from Chert’s Developer page." }
        guard let phone = Chert.number(phone) else { return "Write your number with its country code, such as +1 415 555 0132." }
        let trial = Chert(project: project, key: key, base: base)
        defer { trial.close() }
        switch await trial.line() {
        case .failure(let trouble): return trouble.words
        case .success(nil): return "This project has no line yet. Get one at Chert first."
        case .success: break
        }
        guard Keychain.own.save(key, as: "chert") else { return "The keychain of this Mac did not take the key." }
        (self.project, self.phone) = (project, phone)
        UserDefaults.standard.set(project, forKey: "line.project")
        UserDefaults.standard.set(phone, forKey: "line.phone")
        wanted = true
        return nil
    }

    func forget() {
        wanted = false
        Keychain.own.remove("chert")
        (project, phone) = ("", "")
        for name in ["line.project", "line.phone", "line.done"] { UserDefaults.standard.removeObject(forKey: name) }
    }

    // MARK: Texts

    func start() {
        stop()
        guard ready else { return }
        state = .checking
        reading = Task {
            let test = base != Chert.home ? "ftk_test" : nil
            guard let key = await Task.detached(operation: { test ?? Keychain.own.read("chert") }).value, !Task.isCancelled else {
                if !Task.isCancelled { state = .wrong("The key is not in the keychain any more.") }
                return
            }
            let chert = Chert(project: project, key: key, base: base)
            self.chert = chert
            if case .success(let found) = await chert.line() { line = found }
            // Nobody can text a Mac that sleeps.
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Fastdive waits for a call or a text")
            if pace == nil { calls.start() }
            while !Task.isCancelled { await read(chert) }
        }
    }

    func stop() {
        reading?.cancel()
        reading = nil
        ringing?.cancel()
        chert?.close()
        chert = nil
        jobs = []
        turn?.cancel()
        waited = 0
        if mine { dive.stop() }
        call?.close()
        calls.stop()
        awake.map(ProcessInfo.processInfo.endActivity)
        awake = nil
        state = .off
    }

    private func read(_ chert: Chert) async {
        var wait = Date().timeIntervalSince(talked) < 120 ? 1.5 : 3
        let answer = await chert.texts()
        guard !Task.isCancelled else { return }
        switch answer {
        case .failure(let trouble):
            wait = max(trouble.wait, trouble.lasts ? 60 : 3)
            state = .wrong(trouble.words)
        case .success(let texts):
            state = .on
            for text in texts where !done.contains(text.id) {
                done = (done + [text.id]).suffix(200)
                UserDefaults.standard.set(done, forKey: "line.done")
                // What came while the Mac was away is old news, and could surprise the person now.
                guard text.from == String(phone.suffix(4)) else { continue }
                if Date().timeIntervalSince(text.at) < 180 { take(text) } else { miss(text) }
            }
        }
        try? await Task.sleep(for: .seconds(pace ?? wait))
    }

    /// A text came through late, so it does nothing. If it was an answer, the person thinks that it counted.
    private func miss(_ text: Chert.Text) {
        let open = letters.open(in: dive.unanswered).filter { $0.sent < text.at }
        guard !open.isEmpty, Letters.answer(in: text.text) != .other else { return }
        say("Your answer reached me too late, so I didn’t count it. " + Letters.which(open))
    }

    private func take(_ text: Chert.Text) {
        let said = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return }
        line = text.line.isEmpty ? line : text.line
        talked = Date()
        wrote = Date()
        now = (text.id, 0)
        ask(said, at: text.at, call: nil)
    }

    /// Texts the person. Each answer has a name of its own, so none can go out twice.
    private func post(_ text: String) async -> Chert.Trouble? {
        guard let chert, let line else { return Chert.Trouble(words: "The line is not ready.", lasts: false) }
        now.answers += 1
        let id = "fastdive-\(now.id.isEmpty ? UUID().uuidString : now.id)-\(now.answers)"
        talked = Date()
        let trouble = await chert.send(text, to: phone, on: line, id: id)
        if let trouble { NSLog("Fastdive could not text: %@", trouble.words) }
        return trouble
    }

    /// Words that the person may answer with a yes of another kind.
    private func send(_ text: String) {
        letters.said = Date()
        say(text)
    }

    /// Something that the person asked for earlier has come, such as a reminder.
    func bring(news text: String) { if state == .on { send(text) } }

    /// Words about a question that went out.
    private func say(_ text: String) { Task { await post(text) } }

    /// Puts questions to the person by text, below `before`. From then on an answer by text counts,
    /// each for its own question, and those of other parts wait for it.
    @discardableResult
    func put(_ questions: [Dive.Question], before: String = "") async -> Chert.Trouble? {
        let new = questions.map { letters.add($0) }
        questions.forEach { dive.hold($0, for: min(60, letters.time)) }
        let own = mine
        trouble = nil
        let failed = await post(([before] + new.map { $0.text(own: own) }).filter { !$0.isEmpty }.joined(separator: "\n\n"))
        letters.went(new, failed == nil)
        if failed == nil { questions.forEach { dive.hold($0, for: letters.time) } } else { trouble = failed?.words }
        return failed
    }

    // MARK: Requests

    /// It works for the person on the line, and not for a part of the app.
    private var mine: Bool { dive.caller === self || dive.caller is Listener }

    /// What somebody wants, by text or in a call.
    func ask(_ text: String, at: Date = Date(), call: Listener?) {
        let caller: Caller = call ?? self
        let stop = Name.objection(in: text) == .stop
        if dive.caller != nil, stop {
            if let question = dive.question { letters.answered(question, false) }
            return dive.stop()
        }
        if let call {
            if heard(text, call) { return }
        } else {
            switch letters.meaning(of: text, at: at, waiting: dive.unanswered) {
            case .other: break
            case .again: return
            case .answer(let letter, let yes): return answer(letter, yes)
            case .late(let letter): return late(letter)
            case .unclear(let open): return say(Letters.which(open))
            }
        }
        switch Talk.report(Name.request(in: text) ?? text) {
        case .now: return report(call)
        case .past:
            if let recent { return tell(recent(), call) }
        case .none: break
        }
        // Another wish instead of an answer.
        if let question = dive.question, !question.outside, mine || letters.has(question) {
            letters.answered(question, false)
            if dive.reply(false, to: question, from: caller), mine { watch() }
        } else if stop, dive.caller == nil {
            return caller.ends("Nothing is running.")
        }
        jobs.append(Job(text: text, call: call))
        next()
    }

    /// The person's text answers this question.
    private func answer(_ letter: Letters.Letter, _ yes: Bool) {
        if yes, !letter.question.outside, locked() { return say("Your Mac is locked, so I can’t do that on it. The question still waits.") }
        letters.answered(letter.question, yes)
        let listener: Listener? = call.flatMap { $0.open ? $0 : nil }
        guard dive.reply(yes, to: letter.question, from: listener ?? self) else { return late(letter) }
        if letter.question.outside {
            let who = letter.question.who
            say("Okay, \(yes ? "yes" : "no").\(who.isEmpty ? "" : " I told \(who).")")
        } else if mine {
            watch()
        }
        if let listener, !letter.question.outside || told?.ticket == letter.question.ticket { speak("Got it.", listener) }
        told = nil
    }

    /// The answer came when the question was over, so it answers nothing, also not the next one.
    private func late(_ letter: Letters.Letter) {
        letters.answered(letter.question, letter.yes)
        // Its own question has no end at the Mac, but an old one takes no yes from here.
        if let still = dive.unanswered.first(where: { $0.ticket == letter.question.ticket }) {
            Task { await put([still], before: "That was a while ago, so I ask you again.") }
            return
        }
        let title = "“\(letter.question.title)”"
        guard let yes = letter.yes else { return say("That came too late, so it didn’t count. \(title) is over.") }
        say("\(title) was already answered\(letter.answered == nil ? " at your Mac" : ""), with \(yes ? "yes" : "no").")
    }

    /// Somebody in a call answers what they have heard. A voice can be copied, and others may call
    /// this line too. So a yes to what is hard to undo takes a text from the person's own number.
    private func heard(_ text: String, _ call: Listener) -> Bool {
        let own = dive.caller === call ? dive.question.flatMap { $0.outside ? nil : $0 } : nil
        guard let question = own ?? told, let yes = Talk.answer(in: text) else { return false }
        if yes, question.grave {
            speak("Reply yes to the text that I sent you.", call)
            return true
        }
        told = nil
        letters.answered(question, yes)
        if !dive.reply(yes, to: question, from: call) {
            speak("That’s over already.", call)
        } else if question.outside {
            speak("Okay, \(yes ? "yes" : "no").", call)
        }
        return true
    }

    /// Words for somebody in a call. While it works for them, they are not the last ones.
    private func speak(_ text: String, _ call: Listener) { dive.caller === call ? call.says(text) : call.ends(text) }

    private func tell(_ text: String, _ call: Listener?) { if let call { speak(text, call) } else { send(text) } }

    /// Says at once what goes on, without a model, and brings up what waits for the person.
    private func report(_ call: Listener?) {
        Task {
            let now = dive.phase == .working ? doing : nil
            var parts = [now.map { "I’m working on “\($0.request.prefix(120))”.\($0.step.isEmpty ? "" : " Right now: \($0.step).")" } ?? "I’m not doing anything right now."]
            for (name, title) in [("agents", "Agents"), ("job", "Jobs"), ("routine", "Routines")] {
                if let words = await list(name) { parts.append("\(title): \(words.prefix(call == nil ? 600 : 200))") }
            }
            let waiting = dive.unanswered.filter { $0.outside || !locked() }
            if let call {
                if let question = waiting.first { parts.append(bring(question)) }
                return speak(parts.joined(separator: " "), call)
            }
            let out = letters.open(in: waiting)
            if !out.isEmpty { parts.append(Letters.which(out)) }
            let new = waiting.filter { q in !out.contains { $0.question.ticket == q.ticket } }.prefix(3)
            if new.isEmpty { send(parts.joined(separator: "\n\n")) } else { await put(Array(new), before: parts.joined(separator: "\n\n")) }
        }
    }

    /// What another part of the app says about its things, if it is there and quick.
    private func list(_ name: String) async -> String? {
        guard let tool = dive.tools[name] else { return nil }
        return await withCheckedContinuation { then in
            var waits = true
            let end = { (words: String?) in
                if waits { then.resume(returning: words) }
                waits = false
            }
            Task {
                let answer = await tool(Data(#"{"do":"list"}"#.utf8))
                end(answer.ok && !answer.text.isEmpty ? answer.text : nil)
            }
            Task {
                try? await Task.sleep(for: .seconds(3))
                end(nil)
            }
        }
    }

    /// A question in words for somebody in a call, who can answer it from now on.
    private func bring(_ question: Dive.Question) -> String {
        told = question
        dive.hold(question, for: 300)
        if question.grave, letters.open(in: [question]).isEmpty { Task { await put([question]) } }
        let (start, isCut) = question.start(240)
        let what = [start, isCut ? "There is more of it" : "", question.reading].filter { !$0.isEmpty }.map { "\($0). " }.joined()
        return "\(question.who.isEmpty ? "I have a question for you:" : "\(question.who) asks:") \(question.title) \(what)"
            + (question.grave ? "I’ve texted you. Reply yes there." : "Say yes or no.")
    }

    private func next() {
        turn?.cancel()
        guard !jobs.isEmpty else { return waited = 0 }
        // People who talk near the Mac must not keep a caller waiting for long.
        guard dive.free || (waited >= 5 && dive.hearing) else {
            if waited == 15 {
                let words = "Somebody is using Fastdive at your Mac. You’re next."
                if let call = jobs[0].call, call.open { call.says(words) } else { send(words) }
            }
            turn = Task {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                // What it does for a caller has no such limit.
                if dive.caller == nil { waited += 1 }
                next()
            }
            return
        }
        waited = 0
        let job = jobs.removeFirst()
        let caller: Caller = job.call.flatMap { $0.open ? $0 : nil } ?? self
        if let why = dive.take(job.text, from: caller) {
            caller.ends(why)
            return next()
        }
        watch()
    }

    /// Keeps an eye on what it does for a caller.
    private func watch() {
        limit?.cancel()
        limit = Task {
            // A text about a long job, so that nobody waits for nothing.
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, dive.caller === self, dive.question == nil { send("On it.") }
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled, mine { dive.stop() }
        }
    }

    func says(_ text: String) {}

    func asks(_ question: String, _ detail: String, grave: Bool) {
        // It may have gone out during the call that is over now.
        guard let asked = dive.question, letters.open(in: [asked]).isEmpty else { return }
        Task {
            // Nobody can answer a question that did not arrive.
            if await put([asked]) != nil { _ = dive.reply(false, to: asked, from: self) }
        }
    }

    func ends(_ text: String) {
        limit?.cancel()
        send(dive.shown(text))
    }

    // MARK: Calls

    private func answer(_ wire: Wire) {
        // A line has one call at a time, so an older one is over.
        call?.close()
        told = nil
        let call = Call(wire, names: dive.names)
        call.onGreet = { [weak self] in
            guard let self, let question = dive.unanswered.first(where: { $0.outside || !self.locked() }) else { return "Hi, it’s Fastdive. What do you need?" }
            return "Hi, it’s Fastdive. " + bring(question)
        }
        call.onRequest = { [weak self, unowned call] in self?.ask($0, call: call) }
        call.onAsk = { [weak self] in self?.asks($0, $1, grave: true) }
        call.onMiss = { [weak self] in if let self { send(dive.shown($0)) } }
        call.onStop = { [weak self] in if self?.dive.caller != nil { self?.dive.stop() } }
        call.onClose = { [weak self, unowned call] in
            guard let self else { return }
            // The rest goes by text.
            now = ("", 0)
            dive.pass(from: call, to: self)
            if self.call === call { (self.call, told) = (nil, nil) }
        }
        self.call = call
        dive.expect()
    }

    /// Whether it could call the person now.
    var rings: Bool { chert != nil && line != nil && call == nil && ringing == nil && (calls.state == .on || pace != nil) }

    /// Calls the person, who missed the text about this question. When they answer, the helper
    /// brings the sound here as for any other call, and it begins with the question.
    func ring(about question: Dive.Question) {
        guard ringing == nil, let kit = kit() else { return trouble = "Calls need a new Set Up in Phone Line." }
        ringing = Task {
            await ring(about: question, through: kit)
            ringing = nil
        }
    }

    func ring(about question: Dive.Question, through kit: LiveKit) async {
        guard let chert, let line else { return }
        let room = "fastdive-\(UUID().uuidString)"
        let waits = { [dive] in dive.unanswered.contains { $0.ticket == question.ticket } }
        guard let helper = await kit.open(room), waits() else { return await kit.close(room) }
        switch await chert.call(phone, on: line, id: room, at: kit.address, pass: kit.pass(to: room), helper: helper) {
        case .failure(let why):
            NSLog("Fastdive could not call: %@", why.words)
            trouble = why.words
        case .success(let id):
            var stage = Chert.Stage.rings
            let last = Date() + 60
            while stage == .rings, waits(), !Task.isCancelled, Date() < last {
                stage = await chert.stage(of: id)
                if stage == .rings { try? await Task.sleep(for: .seconds(pace ?? 1)) }
            }
            // The sound comes another way, so it may be here a moment later.
            for _ in 0..<50 where stage == .taken && call == nil && !Task.isCancelled { try? await Task.sleep(for: .seconds(0.1)) }
            if stage == .taken { call?.greet() }
            while stage == .taken, call?.open == true, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            if stage != .over { await chert.end(id) }
        }
        await kit.close(room)
    }
}

/// Keeps and gets the screen on, because nothing can be seen or pressed on one that sleeps.
enum Awake {
    static func wake() async {
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Fastdive has a request" as CFString, kIOPMUserActiveLocal, &id)
        try? await Task.sleep(for: .seconds(1.5))
    }
}
