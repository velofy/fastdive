import AppKit
import FastdiveKit

/// Requests that run by themselves at a set time, and reminders.
///
/// Nothing gets in here without a yes of the person, because the text on a page could make Claude
/// ask for something that acts later, when nobody looks. Each run goes the way of all requests, so
/// what is hard to undo still asks, and without an answer it does not happen.
@MainActor
final class Routines: Feature, Caller {
    /// What it has to know of the clock, the person and the room. Tests play it.
    @MainActor struct Around {
        var now: () -> Date = { Date() }
        var clock: () -> Calendar = { .wall }
        /// Seconds since the person last touched the keyboard or the mouse.
        var still: () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) }
        /// The screen is locked or asleep.
        var away: () -> Bool = { false }
        var calls: () -> Bool = { Room.isInCall }
        var presents: () -> Bool = { Room.isPresenting }
        /// How long the person can put off what is about to start, and how long a question waits.
        var moment = 5.0, patience = 120.0
    }

    private(set) var list: [Routine] = []
    /// Everything that it tells the person, and whether they asked for it by text or in a call.
    /// Somebody who is not at the Mac can get it from here.
    var onNews: ((_ text: String, _ remote: Bool) -> Void)?

    private let dive: Dive
    private let file: URL
    private let around: Around
    private var turn: Task<Void, Never>?
    private var ready = false

    /// The routine that runs now, and what became of it.
    private struct Run {
        let routine: Routine
        /// The person wants it now, and did not wait for its time.
        let asked: Bool
        var began = false
        /// How it ended. Without that, somebody at the Mac stopped it.
        var ok: Bool?
        /// Why the last step did not work.
        var stuck: String?
        /// Why it was given up.
        var given: String?
    }
    private var run: Run?
    private var limit: Task<Void, Never>?
    private var doubt: Task<Void, Never>?
    /// What the person wants to run now, and since when.
    private var wanted: (id: UUID, at: Date)?
    /// Not before then, and how often it was put off.
    private var later: [UUID: (until: Date, times: Int)] = [:]
    /// What stood in the way, for those that are due.
    private var held: [UUID: String] = [:]
    /// The bubble that was up last, for a "not now" that comes with the name.
    private var bubble: (id: UUID, at: Date)?
    /// Routines that wait for a yes, by their name.
    private var asking: [String: Task<Void, Never>] = [:]

    private struct News {
        let text: String, from: Date
        /// What it belongs to, to say with it when it comes late.
        var late = ""
        var again = false
    }
    private var news: [News] = []

    /// A run that is later than this is left out. Nine o'clock is over at noon.
    private static let late = 3 * 3600.0
    /// Somebody who presents all day still hears it at some time.
    private static let show = 90 * 60.0

    init(_ dive: Dive, file: URL = .applicationSupportDirectory.appending(path: "Fastdive/routines.json"), around: Around? = nil) {
        (self.dive, self.file, self.around) = (dive, file, around ?? Around())
        dive.tools["routine"] = { [weak self] in self?.use($0) ?? (false, "This part of Fastdive is not there.") }
        dive.takers.append { [weak self] in self?.puts(off: $0) ?? false }
        dive.onNote.append { [weak self] in self?.hear($0) }
        load()
    }

    func begin() {
        guard !ready else { return }
        ready = true
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        }
        look()
    }

    // MARK: Time

    /// Looks what is due, now and whenever it has to.
    private func look() {
        guard ready else { return }
        turn?.cancel()
        turn = Task { [weak self] in
            while !Task.isCancelled, let wait = self?.tick() { try? await Task.sleep(for: .seconds(wait)) }
        }
    }

    /// Does one thing that can be done now. The answer is when to look again, in seconds.
    @discardableResult
    func tick() -> Double {
        let now = around.now(), clock = around.clock()
        mend(now, clock)
        var due: [(routine: Routine, at: Date)] = []
        var over: [(routine: Routine, at: Date)] = []
        for routine in list where routine.paused == nil && routine.id != run?.routine.id {
            guard let at = routine.missed(by: now, clock) else { continue }
            if routine.says {
                past(routine)
                tell(now.timeIntervalSince(at) < 120 ? "Reminder: \(routine.what)" : "Reminder for \(clock.said(at, now)): \(routine.what)", remote: routine.remote)
            } else if now.timeIntervalSince(at) > Self.late {
                over.append((routine, at))
            } else {
                due.append((routine, at))
            }
        }
        skip(over, now, clock)
        due.sort { $0.at < $1.at }
        // What one has found comes before the next one starts.
        say(now)
        if run == nil { start(due, now) }
        let away = dive.away || around.away()
        if wanted != nil || !due.isEmpty || !news.isEmpty { return away || news.allSatisfy(\.again) && due.isEmpty && wanted == nil ? 5 : 1 }
        if run != nil { return 1 }
        let next = list.compactMap { $0.paused == nil ? $0.due(clock) : nil }.min()
        return min(max(next?.timeIntervalSince(now) ?? 600, 0.05), 600)
    }

    /// Somebody set the clock back, so what is dealt with lies ahead.
    private func mend(_ now: Date, _ clock: Calendar) {
        for i in list.indices where list[i].since > now {
            list[i].since = now
            if let day = list[i].day, day > clock.stamp(now) { list[i].day = nil }
        }
    }

    /// Its time is dealt with. That is written down before it runs, so that it never runs twice.
    private func past(_ routine: Routine) {
        guard let i = list.firstIndex(where: { $0.id == routine.id }) else { return }
        let now = around.now(), clock = around.clock()
        if routine.once {
            list.remove(at: i)
        } else {
            list[i].day = list[i].missed(by: now, clock).map(clock.stamp) ?? list[i].day
            list[i].since = now
        }
        (later[routine.id], held[routine.id]) = (nil, nil)
        save()
    }

    /// Leaves out what is long over, and says so.
    private func skip(_ over: [(routine: Routine, at: Date)], _ now: Date, _ clock: Calendar) {
        guard let (routine, at) = over.first else { return }
        let why = held[routine.id] ?? "your Mac was asleep or off"
        over.forEach { past($0.routine) }
        let names = over.map { "“\($0.routine.name)”" }
        let text = names.count > 1 ? "I left out \(names.joined(and: "and")), because their time is long over."
            : "I left out \(names[0]). It was due \(clock.said(at, now)), but \(why)."
        tell(text, remote: over.contains { $0.routine.remote })
    }

    // MARK: Running

    /// Why nothing can start now.
    private func hindrance(_ at: Date, asked: Bool) -> String? {
        if dive.away || around.away() { return "your Mac was locked or asleep" }
        if !dive.ready { return "I had no connection" }
        if dive.show { return "“Only Show Me How” is on" }
        if !dive.free || dive.phase != .idle || dive.question != nil || !dive.words.isEmpty { return "I was busy" }
        if !asked, around.still() < 5 { return "you were using your Mac" }
        if around.calls() { return "you were in a call" }
        if around.presents(), around.now().timeIntervalSince(at) < Self.show { return "you were presenting" }
        return nil
    }

    private func start(_ due: [(routine: Routine, at: Date)], _ now: Date) {
        if let (id, at) = wanted {
            guard let routine = list.first(where: { $0.id == id }) else { return wanted = nil }
            if let why = hindrance(at, asked: true) {
                guard now.timeIntervalSince(at) > 600 else { return }
                wanted = nil
                return tell("I could not start “\(routine.name)”, because \(why).", remote: routine.remote)
            }
            wanted = nil
            run = Run(routine: routine, asked: true)
            return go()
        }
        guard let (first, at) = due.first(where: { later[$0.routine.id].map { $0.until <= now } ?? true }) else { return }
        if let why = hindrance(at, asked: false) { return due.forEach { held[$0.routine.id] = why } }
        run = Run(routine: first, asked: false)
        bubble = (first.id, now)
        Task {
            let go = await dive.warn("“\(first.name)” starts now.", for: around.moment)
            // The person may have changed it in the meantime.
            guard list.contains(first) else { return run = nil }
            if go == true, hindrance(at, asked: false) == nil { return self.go() }
            run = nil
            if go == false { dive.announce(put(off: first)) } else { wait(60, for: first.id) }
        }
    }

    private func go() {
        guard let routine = run?.routine else { return }
        if dive.take(routine.what, from: self) != nil {
            run = nil
            return wait(60, for: routine.id)
        }
        limit = Task {
            try? await Task.sleep(for: .seconds(600))
            if !Task.isCancelled { give(up: "It took more than ten minutes.") }
        }
    }

    private func give(up why: String) {
        guard run != nil, dive.caller === self else { return }
        run?.given = why
        dive.stop()
    }

    private func wait(_ seconds: Double, for id: UUID) { later[id] = (around.now() + seconds, later[id]?.times ?? 0) }

    /// Somebody said "not now" with the name, so it came as a request.
    private func puts(off text: String) -> Bool {
        guard let bubble, around.now().timeIntervalSince(bubble.at) < 30, Talk.isLater(text), let routine = list.first(where: { $0.id == bubble.id }) else { return false }
        self.bubble = nil
        dive.finish(put(off: routine))
        return true
    }

    /// Not now. It asks once more, and then it is for the next time. The answer is what to say.
    private func put(off routine: Routine) -> String {
        bubble = nil
        guard later[routine.id]?.times ?? 0 == 0 else {
            past(routine)
            return "Okay, I’ll leave it out this time."
        }
        later[routine.id] = (around.now() + 900, 1)
        return "Okay, in fifteen minutes."
    }

    // MARK: The caller

    var here: Bool { true }

    func says(_ text: String) {}

    func asks(_ question: String, _ detail: String, grave: Bool) {
        doubt?.cancel()
        doubt = Task {
            try? await Task.sleep(for: .seconds(around.patience))
            if !Task.isCancelled, dive.question != nil { give(up: "It asked “\(question)”, and nobody answered, so I left it.") }
        }
    }

    /// What happens in its own request.
    private func hear(_ note: Dive.Note) {
        guard let run, dive.caller === self else { return }
        switch note {
        case .asked:
            self.run?.began = true
            if !run.asked || run.routine.once { past(run.routine) }
        case .step(_, _, let why): self.run?.stuck = why
        case .done(_, let ok): self.run?.ok = ok
        case .answered, .aside: break
        }
    }

    func ends(_ text: String) {
        limit?.cancel()
        doubt?.cancel()
        guard let run else { return }
        self.run = nil
        let routine = run.routine
        defer { look() }
        if !run.began { wait(60, for: routine.id) }
        if let given = run.given { return failed(routine, given) }
        // Somebody at the Mac was quicker, so nothing has happened.
        guard run.began else {
            if run.asked, text != "Stopped." { wanted = (routine.id, around.now()) }
            return
        }
        guard let ok = run.ok else { return tell("I stopped “\(routine.name)” halfway, because you needed me or your Mac.", remote: routine.remote) }
        // The person said so.
        if text == "Stopped." { return }
        guard ok, run.stuck == nil else { return failed(routine, text) }
        change(routine) { $0.fails = 0 }
        tell(text == "Done." ? "“\(routine.name)” is done." : text, late: routine.name, remote: routine.remote)
    }

    private func failed(_ routine: Routine, _ why: String) {
        change(routine) {
            $0.fails += 1
            if $0.fails >= 3 { $0.paused = why }
        }
        let rests = list.first { $0.id == routine.id }?.paused != nil
        tell(rests ? "“\(routine.name)” did not work three times in a row, so I paused it. \(why)" : "“\(routine.name)” did not work. \(why)", remote: routine.remote)
    }

    // MARK: Telling

    private func tell(_ text: String, late: String = "", remote: Bool) {
        news.append(News(text: text, from: around.now(), late: late))
        onNews?(text, remote)
    }

    /// Says what is new, as soon as nobody else can hear or see it. When the person seems to be out
    /// of the room, it says it once more when they come back.
    private func say(_ now: Date) {
        guard let i = news.firstIndex(where: { !$0.again || around.still() < 10 }), !dive.away, !around.away(), dive.free, dive.phase == .idle, dive.question == nil, dive.words.isEmpty, run == nil,
              !around.calls(), !around.presents() || now.timeIntervalSince(news[i].from) > Self.show else { return }
        var item = news.remove(at: i)
        let late = !item.late.isEmpty && now.timeIntervalSince(item.from) > 60
        dive.announce((item.again ? "While you were away: " : late ? "\(item.late): " : "") + item.text)
        guard !item.again, around.still() > 180 else { return }
        item.again = true
        news.append(item)
    }

    // MARK: The tool

    private struct Wish: Decodable {
        let `do`: String
        let name, what, say, time, date: String?
        let days: [String]?
        let minutes: Int?
    }

    private func use(_ json: Data) -> (ok: Bool, text: String) {
        guard let wish = try? JSONDecoder().decode(Wish.self, from: json) else { return (false, "That input does not fit the tool.") }
        let own = dive.caller === self
        if own, ["add", "run"].contains(wish.do) { return (false, "This request is a routine itself, and a routine cannot add or run another one.") }
        if wish.do == "add" { return add(wish) }
        if wish.do == "list" { return (true, told) }
        guard let routine = find(wish.name) else {
            return (false, list.isEmpty ? "There are no routines." : "There is no single routine of that name. There are: \(list.map(\.name).joined(separator: ", ")).")
        }
        switch wish.do {
        case "run":
            now(routine)
            return (true, "“\(routine.name)” starts as soon as you are done\(around.calls() ? " and the call is over" : ""). Say no more than: okay.")
        case "remove":
            remove(routine)
            return (true, "“\(routine.name)” is gone.")
        case "pause":
            pause(routine)
            return (true, "“\(routine.name)” is paused.")
        case "resume":
            return (true, resume(routine))
        default:
            return (false, "The tool cannot do that.")
        }
    }

    /// All of them, for Claude.
    private var told: String {
        let now = around.now(), clock = around.clock()
        if list.isEmpty { return "There are no routines and no reminders." }
        return list.map { r in
            let next = r.paused.map { $0.isEmpty ? "paused" : "paused, because: \($0)" } ?? (r.once ? nil : r.due(clock).map { "next \(clock.day($0, now))" })
            return "\(r.name): \(r.when(now, clock))\(next.map { ", \($0)" } ?? ""). \(r.says ? "Reminds of" : "Does"): \(r.what)"
        }.joined(separator: "\n")
    }

    /// The routine that somebody means. "The inbox routine" is Inbox.
    private func find(_ name: String?) -> Routine? {
        let words = Self.key(name ?? "")
        if words.isEmpty { return list.count == 1 ? list[0] : nil }
        if let same = list.first(where: { Self.key($0.name) == words }) { return same }
        let like = list.filter { Self.key($0.name).contains(words) || words.contains(Self.key($0.name)) }
        return like.count == 1 ? like[0] : nil
    }

    private static func key(_ name: String) -> String {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !["the", "my", "routine", "reminder"].contains($0) }.joined(separator: " ")
    }

    private func add(_ wish: Wish) -> (ok: Bool, text: String) {
        let now = around.now(), clock = around.clock()
        var (what, says) = (Routine.clean(wish.say ?? wish.what ?? ""), wish.say != nil)
        if !says, let ask = what.prefixMatch(of: #/(?:please )?remind me (?:to |that |about )?/#.ignoresCase()) { (what, says) = (String(what[ask.range.upperBound...]).capital, true) }
        let name = String(Routine.clean(wish.name ?? "").prefix(40))
        guard !what.isEmpty, !Self.key(name).isEmpty else { return (false, "It needs a name, and what to do or to say.") }
        guard Routine.fits(what) else { return (false, "That is too long to read it back. Put it in fewer words, 200 characters at most, and leave nothing out that matters.") }
        guard list.count + asking.count < 40 else { return (false, "There are forty already. One of them has to go first.") }
        var new = Routine(name: name, what: what, says: says, since: now, remote: dive.remote)
        if let minutes = wish.minutes {
            guard (1...43200).contains(minutes) else { return (false, "It can be from one minute to thirty days from now.") }
            new.at = now + Double(minutes) * 60
        } else {
            let time = (wish.time ?? "").split(separator: ":").compactMap { Int($0) }
            guard time.count == 2, (0..<24).contains(time[0]), (0..<60).contains(time[1]) else { return (false, "It needs a time, such as 09:00, or minutes from now.") }
            (new.hour, new.minute) = (time[0], time[1])
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            new.days = Set(wish.days ?? []).compactMap { names.firstIndex(of: $0).map { $0 + 1 } }.sorted()
            if new.once {
                new.date = wish.date ?? clock.stamp(now)
                // Without a day it is the next time that the clock shows that.
                if wish.date == nil, new.due(clock) == nil { new.date = clock.date(byAdding: .day, value: 1, to: clock.noon(now)).map(clock.stamp) }
            }
            guard new.due(clock) != nil else { return (false, "That day or time is over, or does not exist. It is \(clock.stamp(now)), \(clock.said(now, now)).") }
        }
        confirm(new, now, clock)
        let when = new.when(now, clock)
        return (true, "It is not kept yet. As soon as you are done, Fastdive reads it back (\(name), \(when): \(what)) and asks the person for a yes. So don’t read it back, and don’t say that it is set. "
            + (new.remote ? "Say that it needs their yes." : "Say no more than: One moment."))
    }

    /// Keeps a routine only after a yes to its name, its time and all of its words.
    private func confirm(_ new: Routine, _ now: Date, _ clock: Calendar) {
        let key = Self.key(new.name), when = new.when(now, clock)
        let old = list.contains { Self.key($0.name) == key }
        let first = new.once ? "" : new.due(clock).map { ", first \(clock.day($0, now))" } ?? ""
        let title = new.says ? "Set the reminder “\(new.name)”?" : old ? "Change the routine “\(new.name)”?" : "Keep the routine “\(new.name)”?"
        let words = new.what.capital + (new.what.last?.isPunctuation == true ? "" : ".")
        let aloud = new.says ? "Shall I remind you \(when)? \(words)" : "\(old ? "" : "New routine: ")\(new.name), \(when)\(first). \(words) \(old ? "Shall I change it to that?" : "Shall I keep it?")"
        // The person changed their mind before they said yes.
        asking[key]?.cancel()
        asking[key] = Task {
            let yes = await dive.ask(.init(title: title, detail: new.what, about: "\(when.capital)\(first)", who: new.remote ? "From your phone" : "", grave: !new.says, aloud: aloud,
                                           patience: new.remote ? around.patience * 5 : around.patience))
            guard !Task.isCancelled else { return }
            asking[key] = nil
            guard yes == true else { return dive.announce(yes == false ? "Okay, I won’t keep it." : "Nobody said yes to “\(new.name)”, so I did not keep it.") }
            let before = list
            if let i = list.firstIndex(where: { Self.key($0.name) == key }) { list[i] = new } else { list.append(new) }
            guard save() else {
                list = before
                return dive.announce("I could not write it down on your Mac, so I did not keep it.")
            }
            look()
            dive.announce(new.once ? "Okay, \(when)." : "Okay, \(when)\(first).")
        }
    }

    // MARK: Changes

    private func change(_ routine: Routine, _ what: (inout Routine) -> Void) {
        guard let i = list.firstIndex(where: { $0.id == routine.id }) else { return }
        what(&list[i])
        save()
        look()
    }

    func now(_ routine: Routine) {
        if routine.says {
            past(routine)
            tell("Reminder: \(routine.what)", remote: routine.remote)
        } else {
            wanted = (routine.id, around.now())
        }
        look()
    }

    func pause(_ routine: Routine) { change(routine) { $0.paused = "" } }

    /// The answer is what to tell about it.
    @discardableResult
    func resume(_ routine: Routine) -> String {
        let now = around.now(), clock = around.clock()
        change(routine) { ($0.paused, $0.fails, $0.since) = (nil, 0, now) }
        guard let next = list.first(where: { $0.id == routine.id })?.due(clock) else {
            remove(routine)
            return "The time of “\(routine.name)” is over, so it is gone."
        }
        return "“\(routine.name)” goes on. It is due \(clock.said(next, now))."
    }

    func remove(_ routine: Routine) {
        list.removeAll { $0.id == routine.id }
        save()
        look()
    }

    // MARK: The file

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let all = try? decoder.decode([Routine].self, from: data), all.allSatisfy(\.isSound) { return list = all }
        // It is kept beside, so that nothing writes over it.
        let aside = file.deletingLastPathComponent().appending(path: "routines-broken-\(Int(around.now().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        tell("I could not read your routines, so none of them will run. Please tell me again what you want.", remote: false)
    }

    /// Only the person can read the file, from its first byte on.
    @discardableResult
    private func save() -> Bool {
        let encoder = JSONEncoder()
        (encoder.dateEncodingStrategy, encoder.outputFormatting) = (.iso8601, [.prettyPrinted, .sortedKeys])
        let folder = file.deletingLastPathComponent(), new = folder.appending(path: ".routines-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? encoder.encode(list), FileManager.default.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        if rename(new.path, file.path) == 0 { return true }
        try? FileManager.default.removeItem(at: new)
        return false
    }

    // MARK: The menu

    func add(to menu: NSMenu) {
        let now = around.now(), clock = around.clock()
        let lines = NSMenu()
        menu.addItem(withTitle: "Routines", action: nil, keyEquivalent: "").submenu = lines
        if list.isEmpty { lines.addItem(withTitle: "Say “every weekday at nine, open my calendar”", action: nil, keyEquivalent: "") }
        // The next one comes first, and those that rest come last.
        func next(_ routine: Routine) -> Date { routine.paused == nil ? routine.due(clock) ?? .distantFuture : .distantFuture }
        for routine in list.sorted(by: { next($0) < next($1) }) {
            let line = lines.addItem(withTitle: routine.name, action: nil, keyEquivalent: "")
            line.subtitle = routine.paused != nil ? "Paused" : routine.due(clock).map { clock.said($0, now).capital }
            let own = NSMenu()
            line.submenu = own
            own.addItem(withTitle: routine.what.count > 60 ? "\(routine.what.prefix(59))…" : routine.what, action: nil, keyEquivalent: "").toolTip = routine.what
            if !routine.once { own.addItem(withTitle: routine.when(now, clock).capital, action: nil, keyEquivalent: "") }
            if let why = routine.paused, !why.isEmpty { own.addItem(withTitle: "Did not work three times in a row", action: nil, keyEquivalent: "").toolTip = why }
            own.addItem(.separator())
            own.addItem(MenuLine("Run Now") { [weak self] in self?.now(routine) })
            own.addItem(routine.paused == nil ? MenuLine("Pause") { [weak self] in self?.pause(routine) } : MenuLine("Resume") { [weak self] in self?.resume(routine) })
            own.addItem(MenuLine("Remove") { [weak self] in self?.remove(routine) })
        }
    }
}
