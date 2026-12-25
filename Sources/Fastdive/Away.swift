import AppKit
import FastdiveKit

/// Reaches the person by text when they are not at the Mac, and can call them when they miss it.
@MainActor
final class Away: Feature {
    private let dive: Dive
    private let phone: Phone

    /// After so many minutes a question goes to the phone too. 0 is never.
    @Live var after = UserDefaults.standard.object(forKey: "away.after") as? Int ?? 1 { didSet { UserDefaults.standard.set(after, forKey: "away.after") } }
    /// Nothing goes out at night.
    @Live var sleeps = UserDefaults.standard.object(forKey: "away.sleeps") as? Bool ?? true { didSet { UserDefaults.standard.set(sleeps, forKey: "away.sleeps") } }
    /// It calls when nobody answers the text.
    @Live var rings = UserDefaults.standard.bool(forKey: "away.rings") { didSet { UserDefaults.standard.set(rings, forKey: "away.rings") } }

    private static let night = (from: 22, to: 8)
    /// The most texts and calls in an hour. An agent that asks all the time must not fill the phone.
    private static let most = (texts: 5, calls: 2)

    /// Since when each question waits.
    private var since: [String: Date] = [:]
    /// The questions that had their text, and their call.
    private var texted: Set<String> = []
    private var rung: Set<String> = []
    private var texts: [Date] = []
    private var calls: [Date] = []
    /// When somebody at the Mac last talked to it. Hands off the keys does not mean that nobody is there.
    private var spoke = Date.distantPast
    private var looking: Task<Void, Never>?

    // A test has a Mac, a clock and a minute of its own.
    /// Seconds since somebody touched the Mac.
    var idle: () -> Double = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) }
    var hour: () -> Int = { Calendar.current.component(.hour, from: Date()) }
    var minute = 60.0

    init(_ dive: Dive, _ phone: Phone) {
        self.dive = dive
        self.phone = phone
        dive.onQuestion.append { [weak self] in if $0 != nil { self?.watch() } }
        dive.onAsk = { [weak self] in self?.watch() }
        dive.onNote.append { [weak self] in if case .asked(_, remote: false) = $0 { self?.spoke = Date() } }
    }

    var offers: [Offer] {
        guard phone.ready else {
            return [Offer("When I’m Away", .holds([Offer("It can text you its questions").with { $0.more = "For that it needs a phone line. See Phone Line." }])).with { $0.place = .panel }]
        }
        var times = [1, 2, 5].map { n in
            let time = "After \(n) \(n == 1 ? "Minute" : "Minutes")"
            return Offer("Text Me \(time)", .turns(after == n) { [weak self] in self?.after = n }).with { $0.short = time }
        }
        times.append(Offer("Never Text Me", .turns(after == 0) { [weak self] in self?.after = 0 }).with { $0.short = "Never" })
        var all = [Offer("Text Me a Question", .picks(times)).with { $0.more = "One that nobody answers at the Mac." }, .gap]
        all.append(Offer("Not from \(Self.clock(Self.night.from)) to \(Self.clock(Self.night.to))", .turns(sleeps) { [weak self] in self?.sleeps.toggle() }))
        if phone.calls.isSetUp { all.append(Offer("Call Me If I Miss the Text", .turns(rings) { [weak self] in self?.rings.toggle() })) }
        if let trouble = phone.trouble { all += [.gap, Offer(trouble)] }
        return [Offer("When I’m Away", .holds(all))]
    }

    func reset() { (after, sleeps, rings) = (1, true, false) }

    private static func clock(_ hour: Int) -> String {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date())?.formatted(date: .omitted, time: .shortened) ?? "\(hour):00"
    }

    /// Looks at what waits, for as long as something does.
    private func watch() {
        guard looking == nil else { return }
        looking = Task {
            while !dive.unanswered.isEmpty {
                look()
                try? await Task.sleep(for: .seconds(minute / 60))
            }
            looking = nil
        }
    }

    private func look() {
        let now = Date(), open = dive.unanswered, tickets = Set(open.map(\.ticket))
        since = since.filter { tickets.contains($0.key) }
        texted.formIntersection(tickets)
        rung.formIntersection(tickets)
        texts.removeAll { now.timeIntervalSince($0) > 60 * minute }
        calls.removeAll { now.timeIntervalSince($0) > 60 * minute }
        // The practice of the tour is for somebody who looks at the screen.
        for question in open where question.who != Script.practice {
            let began = since[question.ticket] ?? now
            since[question.ticket] = began
            guard reaches else { continue }
            if let letter = phone.letters.open(in: [question]).first {
                call(about: letter)
            } else if !texted.contains(question.ticket), texts.count < Self.most.texts {
                // What it asks for a request by text goes out by itself. Its own steps need a screen that is open.
                if !question.outside, dive.remote || phone.locked() { continue }
                let wait = Double(after) * minute, waited = now.timeIntervalSince(began)
                // Who has asked for something by text is not here.
                let alone = phone.locked() || dive.remote ? .infinity : min(idle(), now.timeIntervalSince(spoke))
                // Nobody has seen it, so it must not end before the text is out.
                if alone >= waited { dive.hold(question, for: wait - waited + minute / 6) }
                if min(alone, waited) >= wait { text(question) }
            }
        }
    }

    /// Whether a question goes to the phone now, if nobody answers it here.
    var reaches: Bool { after > 0 && phone.state == .on && !(sleeps && isNight) }

    private var isNight: Bool {
        let hour = hour()
        return hour >= Self.night.from || hour < Self.night.to
    }

    private func text(_ question: Dive.Question) {
        let at = Date()
        texts.append(at)
        texted.insert(question.ticket)
        Task {
            guard let trouble = await phone.put([question]) else { return }
            texts.removeAll { $0 == at }
            guard !trouble.lasts else { return }
            // The network may be back after the same time once more.
            texted.remove(question.ticket)
            since[question.ticket] = Date()
        }
    }

    private func call(about letter: Letters.Letter) {
        guard rings, phone.rings, !rung.contains(letter.question.ticket), calls.count < Self.most.calls else { return }
        // Who has written since then has seen it.
        guard phone.wrote < letter.sent, Date().timeIntervalSince(letter.sent) >= 2 * minute, phone.locked() || idle() >= 2 * minute else { return }
        rung.insert(letter.question.ticket)
        calls.append(Date())
        phone.ring(about: letter.question)
    }
}

extension Dive.Question {
    /// What makes it this question and no other.
    var ticket: String { "\(outside ? "ask" : "step") \(n)" }
}

/// The questions that went out by text, and which of them an answer means. A yes can cost money. So
/// when it could be meant for another question, or came too late, it answers none.
@MainActor
struct Letters {
    struct Letter {
        let number: Int
        let question: Dive.Question
        /// No other question could be meant, so an answer needs no number.
        let plain: Bool
        /// When Chert took it. Nobody has seen it before that.
        var sent = Date.distantFuture
        /// When the person settled it from elsewhere.
        var answered: Date?
        /// What the answer was, from there or at the Mac.
        var yes: Bool?

        /// Who asks, what it does, and the thing itself as it is.
        func text(own: Bool) -> String {
            let q = question
            let who = q.who.isEmpty ? own ? "" : "Fastdive on your Mac asks: " : "\(q.who) asks: "
            let detail = q.detail.count > 900 ? q.detail.prefix(900) + "…\n(This is only the start of it.)" : q.detail
            return [who + q.title, detail, q.reading, plain ? "Reply yes or no." : "Reply yes \(number) or no \(number)."].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }

    enum Meaning {
        /// It is about something else.
        case other
        /// The same answer twice.
        case again
        case answer(Letter, Bool)
        /// Its question is over.
        case late(Letter)
        /// It could be for any of these, or for one that the person had not seen.
        case unclear([Letter])
    }

    /// So many seconds an answer by text counts.
    var time = 600.0
    /// When it last wrote something else, which a yes can be about too.
    var said = Date.distantPast
    /// Nobody reads and answers a text in less, so such an answer was on its way before.
    var margin = 3.0
    var all: [Letter] = []
    /// The numbers go on after a restart as well as can be, so that an old one means nothing.
    private var next = Int.random(in: 10...99)

    mutating func add(_ question: Dive.Question) -> Letter {
        let now = Date()
        all.removeAll { now.timeIntervalSince($0.sent) > 3600 }
        let plain = all.allSatisfy { ($0.answered ?? now) < now - 30 }
        all.append(Letter(number: next, question: question, plain: plain))
        next = next == 99 ? 10 : next + 1
        return all[all.count - 1]
    }

    /// Chert has taken these, or not.
    mutating func went(_ letters: [Letter], _ well: Bool) {
        let numbers = letters.map(\.number)
        if !well { return all.removeAll { numbers.contains($0.number) } }
        for i in all.indices where numbers.contains(all[i].number) { all[i].sent = Date() }
    }

    /// The person knows from here on that this one is settled.
    mutating func answered(_ question: Dive.Question, _ yes: Bool?) {
        for i in all.indices where all[i].question.ticket == question.ticket && all[i].answered == nil { (all[i].answered, all[i].yes) = (Date(), yes) }
    }

    /// The question is over at the Mac, and who reads the text does not know that.
    mutating func over(_ question: Dive.Question, _ yes: Bool?) {
        for i in all.indices where all[i].question.ticket == question.ticket && all[i].answered == nil { all[i].yes = yes }
    }

    func has(_ question: Dive.Question) -> Bool { all.contains { $0.question.ticket == question.ticket } }

    /// Those that a text can still answer.
    func open(in waiting: [Dive.Question]) -> [Letter] {
        let now = Date()
        return all.filter { letter in letter.answered == nil && now < letter.sent + time && waiting.contains { $0.ticket == letter.question.ticket } }
    }

    func meaning(of text: String, at: Date, waiting: [Dive.Question]) -> Meaning {
        let open = open(in: waiting), answer = Self.answer(in: text)
        guard answer != .other else { return .other }
        // For a payment or a delete, "ok" is not enough.
        func isSure(_ letter: Letter) -> Bool { ![.unsure, .other].contains(Self.answer(in: text, grave: letter.question.grave)) }
        if let number = text.split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
            guard answer != .unsure, let letter = all.last(where: { $0.number == number }) else { return open.isEmpty ? .other : .unclear(open) }
            if letter.answered != nil { return letter.yes == (answer == .yes) ? .again : .late(letter) }
            guard open.contains(where: { $0.number == number }) else { return .late(letter) }
            return isSure(letter) ? .answer(letter, answer == .yes) : .unclear([letter])
        }
        if let only = open.first {
            // After something else that it wrote, a yes can be about that.
            let sure = open.count == 1 && only.plain && all.last?.number == only.number && at > only.sent + margin && said < only.sent
            return sure && isSure(only) ? .answer(only, answer == .yes) : .unclear(open)
        }
        // Whatever it wrote last is what they answer.
        guard answer != .unsure, let last = all.last, !(said > last.sent && at > said + margin) else { return .other }
        guard let answered = last.answered else { return .late(last) }
        if last.yes == (answer == .yes) { return at < answered + 30 ? .again : .other }
        // A change of mind.
        return at < answered + 300 ? .late(last) : .other
    }

    enum Answer { case other, no, yes, unsure }

    /// "Nice" and "I see" may be a yes, so they are none.
    static func answer(in text: String, grave: Bool = false) -> Answer {
        let words = text.filter { !$0.isNumber }
        switch Talk.answer(words, grave: grave) {
        case .yes: return .yes
        case .no: return .no
        case .other:
            guard let loose = Talk.answer(in: words) else { return .other }
            return !loose ? .no : words.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)).lowercased() == "y" ? .yes : .unsure
        }
    }

    /// Asks which one was meant.
    static func which(_ open: [Letter]) -> String {
        let lines = open.map { "\($0.question.who.isEmpty ? "" : "\($0.question.who): ")\($0.question.title) Reply yes \($0.number) or no \($0.number)." }
        return (open.count == 1 ? "This one waits for your answer.\n\n" : "\(open.count) questions wait for your answer.\n\n") + lines.joined(separator: "\n\n")
    }
}
