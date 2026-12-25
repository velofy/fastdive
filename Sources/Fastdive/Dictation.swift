import AppKit
import FastdiveKit

/// Writes what the person says where the cursor is. No model is needed for it, and nothing that it
/// hears or writes leaves the Mac or is kept.
@MainActor
final class Dictation: Feature, Scribe {
    /// What was written in one go, and what stood and waited before it.
    private struct Piece {
        var text: String
        let before: String, held: String
    }

    private let dive: Dive
    private let desk: Desk
    @Live private(set) var on = false
    private var spot = Spot()
    /// The field that the last piece went to, and when.
    private var field: AnyHashable?
    private var wrote = Date.distantPast
    private var pieces: [Piece] = []
    /// The last letters before the cursor, and a full stop that is written once the sentence is
    /// really over.
    private var tail = "", held = ""
    /// Words that are not written yet.
    private var unsure = ""
    private var hint = (text: "", until: Date.distantPast)
    private var heard = Date()
    /// Somebody was in a call already when it began.
    private var called = false
    /// The pieces are written one after the other.
    private var last: Task<Void, Never>?
    private var minding: Task<Void, Never>?
    /// The dictation goes on in this field after a request.
    private var aside: AnyHashable?

    /// So many seconds of silence end it, and so many end a sentence.
    var patience = 60.0, breath = 1.2

    init(_ dive: Dive, desk: Desk = Pen()) {
        self.dive = dive
        self.desk = desk
        dive.takers.append { [unowned self] in
            guard Dictate.starts($0) else { return false }
            begin("I’m writing. Say “stop dictation” to end it.")
            return true
        }
    }

    var offers: [Offer] {
        [Offer(on ? "Stop Dictation" : "Take Dictation", .does { [unowned self] in
            if on { end() } else if dive.ready { dive.obey("take dictation") } else { dive.setUp() }
        }).with { ($0.more, $0.short) = ("It writes what you say where the cursor is. Escape ends it.", on ? "Stop" : "Start") }]
    }

    private func begin(_ words: String) {
        on = true
        aside = nil
        (pieces, field, held, unsure) = ([], nil, "", "")
        (heard, called) = (Date(), dive.isInCall)
        hint = (words, Date() + 6)
        dive.follow(self, hint: words)
        minding?.cancel()
        minding = Task { await mind() }
    }

    /// Ends it, with a few words if there is something to say.
    private func end(_ text: String = "", ok: Bool = true) {
        guard on else { return }
        quit()
        dive.unfollow(text, ok: ok)
    }

    private func quit() {
        on = false
        minding?.cancel()
        desk.halt()
    }

    // MARK: What it hears

    func stops() { quit() }

    func hears(_ text: String) {
        guard !text.isEmpty else { return }
        heard = Date()
        unsure = text
        show()
    }

    func takes(_ text: String) {
        unsure = ""
        show()
        let parts = Dictate.read(text)
        guard !parts.isEmpty else { return }
        (heard, hint.until) = (Date(), .distantPast)
        after { [self] in await take(parts) }
    }

    private func after(_ work: @escaping () async -> Void) {
        last = Task { [last] in
            await last?.value
            if on { await work() }
        }
    }

    private func take(_ parts: [Dictate.Part]) async {
        var text: [Dictate.Part] = []
        for part in parts {
            switch part {
            case .text, .line, .paragraph:
                text.append(part)
                continue
            case .scratch: await takeBack()
            case .stop:
                await write(text, all: true)
                return end()
            case .ask(let request):
                await write(text, all: true)
                return hand(over: request)
            }
        }
        await write(text)
    }

    // MARK: What it writes

    /// Looks where the cursor is by now. Nil means that nothing may be written.
    private func look() async -> Spot? {
        let now = await desk.look()
        guard on else { return nil }
        spot = now
        if let shut = Dictate.shut(now) {
            end(Self.why(shut), ok: false)
            return nil
        }
        if dive.isInCall, !called {
            end("A call began, so I stopped writing.")
            return nil
        }
        return now
    }

    private static func why(_ shut: Dictate.Shut) -> String {
        switch shut {
        case .password: "That’s for a password, so I stopped writing."
        case .private: "That app is private, so I stopped writing."
        case .terminal: "I don’t write in a terminal, so I stopped."
        case .question: "macOS is asking you something, so I stopped writing."
        }
    }

    /// The person has pressed nothing since the last piece, and the cursor is still in its field. Then
    /// it knows better than the app what stands there: some tell nothing, and some tell it late.
    private func untouched(_ spot: Spot) -> Bool { field != nil && spot.field == field && dive.touched < wrote }

    /// `all` is for the end, where no other piece comes that could go on with the sentence.
    private func write(_ parts: [Dictate.Part], all: Bool = false) async {
        guard on, !(parts.isEmpty && held.isEmpty), let spot = await look() else { return }
        guard spot.writable else { return show() }
        if spot.field != field { pieces = [] }
        // When the app tells nothing, what the person wrote in between goes on with a space.
        if !untouched(spot) { (tail, held) = (spot.before ?? (spot.field == field ? "," : ""), "") }
        let was = (tail: tail, held: held)
        var text = ""
        for part in parts {
            switch part {
            case .text(let piece):
                let fit = Dictate.fit(piece, after: tail + text, held: held)
                text += fit.text
                held = fit.held
            // One line is all that there is in a field for a name.
            case .line where spot.lines, .paragraph where spot.lines:
                text += held + (part == .line ? "\n" : "\n\n")
                held = ""
            default: break
            }
        }
        if all, spot.lines, !Talk.isUnfinished(tail + text) {
            text += held
            held = ""
        }
        guard !text.isEmpty else { return }
        let start = Date()
        guard await desk.write(text, in: spot) else {
            (pieces, field, held) = ([], nil, "")
            return say("The cursor went away. Say that again.")
        }
        (field, wrote) = (spot.field, start)
        tail = String((tail + text).suffix(80))
        pieces.append(Piece(text: text, before: was.tail, held: was.held))
        show()
    }

    /// The person has been quiet for a moment, so the sentence is over.
    private func close() async {
        guard !held.isEmpty, !dive.voice.live, let spot = await look() else { return }
        guard untouched(spot) else { return held = "" }
        guard await desk.write(held, in: spot) else { return }
        if !pieces.isEmpty { pieces[pieces.count - 1].text += held }
        tail += held
        held = ""
    }

    private func takeBack() async {
        guard on, let spot = await look() else { return }
        guard let piece = pieces.last, spot.field == field else { return say("There’s nothing of mine to take back.") }
        let start = Date()
        guard await desk.erase(piece.text, in: spot, sure: untouched(spot)) else { return say("I can’t take that back here.") }
        pieces.removeLast()
        (tail, held, wrote) = (piece.before, piece.held, start)
    }

    // MARK: What the person sees

    private func say(_ text: String) {
        hint = (text, Date() + 3)
        show()
    }

    private func show() {
        guard on else { return }
        // Only the end of a long sentence, so that the words never cover the line that they go to.
        var words = unsure
        if words.count > 80 { words = "…" + (words.suffix(80).split(separator: " ", maxSplits: 1).last ?? "") }
        if words.isEmpty, !spot.writable { words = "Click where I should write" }
        if words.isEmpty, hint.until > Date() { words = hint.text }
        dive.shows(words, at: spot.caret)
    }

    // MARK: Over time

    /// Follows the cursor, and ends the dictation when it goes to a place that is not for it.
    private func mind() async {
        var app: String?
        while on, !Task.isCancelled {
            guard let now = await look(), !Task.isCancelled else { return }
            show()
            if now.bundle != app {
                app = now.bundle
                let names = await desk.names()
                if on, !Task.isCancelled { dive.expects(names) }
            }
            let quiet = Date().timeIntervalSince(heard)
            if quiet > patience, !dive.voice.live { return end() }
            if !held.isEmpty, quiet > breath, now.lines, !Talk.isUnfinished(tail) { after { [self] in await close() } }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Words after its name go the way of all requests. After that the dictation goes on, if the
    /// cursor is still in the same field.
    private func hand(over request: String) {
        let place = spot.field
        dive.obey(request)
        aside = place
        guard place != nil else { return }
        Task {
            let start = Date()
            while aside != nil, Date().timeIntervalSince(start) < 60 {
                try? await Task.sleep(for: .milliseconds(150))
                guard aside == place, dive.isDone else { continue }
                aside = nil
                // It did not work, or somebody stopped it.
                if dive.mood == .sorry || dive.phase == .working && dive.mood == .calm { return }
                let now = await desk.look()
                guard dive.isDone, !on, now.field == place, now.writable, Dictate.shut(now) == nil else { return }
                return begin("Go on, I’m writing.")
            }
            aside = nil
        }
    }
}
