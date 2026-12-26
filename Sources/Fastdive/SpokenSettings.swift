import FastdiveKit
import Foundation

/// A setting that somebody can change by saying so.
enum Setting: Equatable {
    case voice(Gender)
    /// The voice after this one, of the same kind if they name none.
    case next(Gender?)
    /// What to think with. Some names can mean two of them.
    case brain([Brain])
    case panel

    /// The setting that the words ask for. They have to be all that was said: "the female voice in this
    /// song is great" is about something else. `apps` are the names of the apps on this Mac, and
    /// `called` says that Fastdive’s name came first.
    static func read(_ text: String, apps: [String] = [], called: Bool = true) -> Setting? {
        guard let said = plain(text) else { return nil }
        func fits(_ pattern: String) -> Bool { said.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil }

        for side in Gender.allCases where fits(takes(side)) { return .voice(side) }
        for side in Gender.allCases where fits(goesOn("(?:\(kind(side)) )")) { return .next(side) }
        if fits(goesOn("")) || fits(change) { return .next(nil) }
        // Without the name, these are also words between people, and "open settings" is about the Mac.
        if fits(controls) || called && fits(settings) { return .panel }
        guard called else { return nil }
        for (name, brains) in names {
            if fits(thinks(name)) { return .brain(brains) }
            // The app of that name is what "switch to" means then.
            if fits("(?:switch|change)(?: over| back)? to (?:\(name))") { return apps.contains { said.hasSuffix(" to \($0.lowercased())") } ? nil : .brain(brains) }
        }
        return fits(thinks("google")) ? .brain([.gemini]) : nil
    }

    // MARK: Words

    /// The words in small letters of English, without manners at both ends. Nil for a question.
    private static func plain(_ text: String) -> String? {
        var words = Talk.shown(text, to: "a").lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var asks = false
        func cut(_ all: [String], end: Bool) -> Bool {
            for manner in all.map({ $0.split(separator: " ").map(String.init) }) where words.count > manner.count {
                guard end ? Array(words.suffix(manner.count)) == manner : words.starts(with: manner) else { continue }
                if end { words.removeLast(manner.count) } else { words.removeFirst(manner.count) }
                if manner.last == "you" { asks = true }
                return true
            }
            return false
        }
        while cut(["please", "hey", "ok", "okay", "now", "so", "and", "then", "just", "yaar", "bhai", "zara", "ab", "abhi", "can you", "could you", "would you", "will you", "i want you to", "i d like you to", "let s", "from now on", "always", "aage se", "hamesha"], end: false) {}
        while cut(["please", "now", "instead", "yaar", "bhai", "na", "ji", "thanks", "thank you", "for me", "from now on", "then"], end: true) {}
        // "Can you use a female voice?" asks for it, and "use a female voice?" does not.
        return text.contains("?") && !asks ? nil : words.joined(separator: " ")
    }

    private static let sound = "(?:voices?|a+[wv]a+[zj]|[vw]o[iy]a?s)"
    private static func kind(_ side: Gender) -> String {
        side == .female ? "(?:female|feminine|fi?mel|phi?mel|femel|wom[ae]n(?: s)?|lady(?: s)?|girl(?: s)?|mahila|aurat|ladki)" : "(?:male|masculine|mel|m[ae]n(?: s)?|guy(?: s)?|boy(?: s)?|purush|mard|a+dmi|ladk[ae])"
    }

    private static let does = "(?:(?:use |change |switch |set |on |istema+l )?(?:karo|kar do|kardo|kar|kar lo|kariye|kijiye)|laga+o|laga do|rakho|chahiye|do|de do|bolo|bol|boliye|baat karo|baat kariye)"

    private static func takes(_ side: Gender) -> String {
        // It sounds the same as the word that a recognizer knows better.
        let short = side == .female ? "female" : "(?:male|mail)", kind = side == .male ? "(?:\(kind(side))|mail)" : kind(side)
        return [
            "(?:a )?\(short) \(sound)",
            "(?:use|take|try|set|give me|i want|i d like|i would like|(?:switch|change|go)(?: it| over| back)? to|(?:speak|talk|answer|reply)(?: to me)? (?:with|in|using)|(?:change|switch|set) (?:your |the )?voice to) (?:(?:a|an|the|your) )?\(kind)(?: sounding)? \(sound)",
            "(?:change|switch|set|turn|make) (?:your |the )?voice (?:to |into )?(?:an? )?\(self.kind(side))",
            "(?:speak|talk|sound) like an? \(self.kind(side))",
            // Hindi has the verb at the end.
            "(?:apni |mujhe |tum )?\(self.kind(side))(?: ki| wali| vali)? \(sound)(?: mein| me| main| se| ko)? \(does)",
            "(?:apni |tum apni )?\(sound)(?: ko)? \(self.kind(side))(?: ki| wali| vali)?(?: mein| me)? (?:\(does)|badlo|badal do)",
        ].joined(separator: "|")
    }

    private static func goesOn(_ kind: String) -> String {
        "(?:(?:use|take|try|give me|i want|i d like|(?:switch|change)(?: over)? to|(?:speak|talk) (?:with|in|using)) )?(?:another|a different|a new|the next|next) \(kind)\(sound)"
            + "|(?:apni |mujhe )?(?:koi )?(?:d[uo]+sri|agli|nayi|aur|alag) \(kind)\(sound)(?: mein| me| main| se)? \(does)"
    }

    private static let change = "(?:change|switch) (?:your )?voices?|(?:apni )?\(sound)(?: ko)? (?:badlo|badal do|change karo|change kar do|change kar)"
    private static let controls = "(?:(?:open|open up|show|show me|bring up) (?:the |your )?)?control panel|(?:apna )?control panel (?:kholo|khol do|khol|dikha+o|dikha do|open karo|open kar do)"
    private static let settings = "(?:(?:open|open up|show|show me) (?:your )?)?settings|(?:apni )?set+ings? (?:kholo|khol do|khol|dikha+o|dikha do|open karo|open kar do)"

    /// How people say what it can think with, and how a recognizer writes that.
    private static let names: [(String, [Brain])] = [
        ("(?:claude|claud|cloud) code", [.code]), ("(?:the )?(?:claude|claud|anthropic)(?: s)? api|anthropic", [.claude]), ("claude|claud", [.code, .claude]),
        ("codex|code x|codecs", [.codex]), ("open ?a ?i(?: s)?(?: api)?", [.openai]), ("(?:google )?gemini(?: api)?", [.gemini]), ("deep ?seek(?: api)?", [.deepseek]),
        ("together ?a ?i(?: api)?", [.together]), ("open ?router", [.openrouter]), ("groq", [.groq]), ("grok", [.xai, .groq]), ("mistral(?: ai)?", [.mistral]), ("x ?a ?i", [.xai]),
        ("fireworks(?: ai)?", [.fireworks]), ("cerebras", [.cerebras]), ("my own (?:address|model|server)|(?:the |my )?local model", [.other]),
    ]

    private static func thinks(_ name: String) -> String {
        [
            "think (?:with|using) (?:\(name))",
            // "Use Google" is about a search.
            name == "google" ? nil : "use (?:\(name))(?: to think| for thinking| as your brain)?",
            "(?:switch|change|set) (?:your |the )?(?:brain|model) to (?:\(name))",
            "(?:\(name)) (?:se|ke saa?th) (?:socho|soch|sochiye)",
            name == "google" ? nil : "(?:\(name)) (?:use|istema+l) (?:karo|kar|kar do|kariye)",
        ].compactMap(\.self).joined(separator: "|")
    }
}

/// Changes settings that somebody at the Mac asks for by voice. `Dive` gives it nothing from a caller,
/// and no page and no model can get here.
@MainActor
final class SpokenSettings: Feature {
    private let dive: Dive
    private let speaks: Speaks
    private let state: @Sendable (Brain) async -> ClaudeCode.State
    private let open: (Controls.Pane?) -> Void

    /// `open` shows the control panel. Whether there is a key can be told without reading it.
    init(_ dive: Dive, speaks: Speaks? = nil, state: @escaping @Sendable (Brain) async -> ClaudeCode.State = { $0.isProgram ? $0.check().state : $0.lacksKey ? .missing : .ready },
         open: @escaping (Controls.Pane?) -> Void) {
        (self.dive, self.speaks, self.state, self.open) = (dive, speaks ?? .own, state, open)
        dive.takers.append { [unowned self] in take($0) }
    }

    private func take(_ text: String) -> Bool {
        guard let setting = Setting.read(text, apps: dive.names, called: dive.called) else { return false }
        let hindi = Talk.isHindi(text) || text.unicodeScalars.contains { (0x900...0x97f).contains($0.value) }
        switch setting {
        case .voice(let side):
            let same = speaks.side == side
            tell(speaks.take(side) ? same ? .same : .new : .unknown, text, hindi)
        case .next(let side):
            tell(speaks.next(side) ? .new : .unknown, text, hindi)
        case .panel:
            open(nil)
            dive.finish(hindi ? "यह रहा control panel." : "Here it is.")
        case .brain(let all):
            think(with: all, text)
        }
        return true
    }

    // MARK: The voice

    private enum Change { case new, same, unknown }

    /// Says it with the new voice, so that is the sample too.
    private func tell(_ change: Change, _ text: String, _ hindi: Bool) {
        if change == .unknown {
            open(.voice)
            return dive.finish("\(speaks.tongue.name) doesn’t say which of its voices are female or male. Listen, and pick one here.", ok: false)
        }
        var words = switch change {
        case .same: hindi ? "यह वैसी ही आवाज़ है। दूसरी के लिए बोलो, दूसरी आवाज़ लगाओ।" : "This is one already. Say “another voice” for the next one."
        default: hindi ? "ठीक है, अब यह मेरी आवाज़ है।" : "Okay, this is my voice now."
        }
        if speaks.lacksKey || speaks.lacksPack {
            words = "Okay. \(speaks.state)"
        } else if !dive.aloud {
            words = "Okay, I have that voice now. But I don’t speak my answers, until you turn that on in the menu."
        }
        Task {
            await speaks.ready()
            // They may have said something else by now.
            if dive.wish == text { dive.finish(words) } else { dive.announce(words) }
        }
    }

    // MARK: What it thinks with

    /// From then on, words and pictures go to another company, so it says to which.
    private func think(with all: [Brain], _ text: String) {
        // A film or somebody in a call could say it too.
        guard !dive.isShared else { return choose("Others can be heard too, so please choose that here.") }
        Task {
            var found: [(brain: Brain, state: ClaudeCode.State)] = []
            for brain in all { found.append((brain, await Task.detached { [state] in await state(brain) }.value)) }
            // Escape, or other words, end this.
            guard dive.wish == text, dive.phase == .working, !dive.isDone else { return }
            let ready = found.filter { $0.state == .ready }.map(\.brain)
            if ready.contains(dive.brain) { return dive.finish("I think with \(dive.brain.name) already.") }
            guard let new = ready.first else { return choose(Self.lacks(found[0].brain, found[0].state)) }
            // Two companies, one sound.
            if ready.count > 1, new != .code { return choose("That can be \(ready.map(\.name).joined(separator: " or ")). Choose it here.") }
            let goes = new.goes.components(separatedBy: ". ").first { $0.contains(" go to ") } ?? new.goes
            dive.think(with: new, saying: "I think with \(new.name) now. \(goes)\(goes.hasSuffix(".") ? "" : ".")")
        }
    }

    private func choose(_ why: String) {
        open(.brain)
        dive.finish(why, ok: false)
    }

    private static func lacks(_ brain: Brain, _ state: ClaudeCode.State) -> String {
        if brain == .other { return "I don’t know your own address yet. You can add it here." }
        if !brain.isProgram { return "\(brain.name) needs a key first. You can add it here." }
        return state == .signedOut ? "\(brain.name) is signed out. You can sign in here." : "\(brain.name) isn’t on this Mac yet. You can get it here."
    }
}
