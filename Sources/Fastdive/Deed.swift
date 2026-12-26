import FastdiveKit
import Foundation

/// One request, from what was asked to how it ended.
struct Deed: Codable, Equatable, Identifiable {
    /// Who asked. `app` is a question of another part of Fastdive, such as for a coding agent.
    enum From: String, Codable { case mac, text, call, routine, app }
    /// `left` is a request that the person spoke into. The next one goes on with it.
    enum End: String, Codable { case done, failed, stopped, left }
    enum Act: Codable, Equatable {
        /// What it did, all that it typed or the address that it opened, where, and why it did not work, if so.
        case step(String, text: String, app: String, why: String?)
        /// Without an answer, nobody gave one.
        case question(String, detail: String, about: String, who: String, yes: Bool?, how: Dive.Question.How?)

        var failed: Bool { if case .step(_, _, _, let why?) = self { why != Deed.halted } else { false } }
        var refused: Bool { if case .question(_, _, _, _, false?, _) = self { true } else { false } }
        var isStep: Bool { if case .step = self { true } else { false } }
    }

    /// What Hands say about a step that the person ended.
    static let halted = "it was stopped"

    var id = UUID()
    var at = Date()
    var from = From.mac
    var asked = ""
    var acts: [Act] = []
    /// Its last words.
    var words = ""
    /// Nothing for a request that still runs, or that Fastdive did not live to finish.
    var end: End?

    var failed: Bool { end == .failed || acts.contains(where: \.failed) }
    var refused: Bool { acts.contains(where: \.refused) }

    // MARK: In words

    /// What stands at the top of it.
    var title: String {
        guard asked.isEmpty, case .question(let title, _, _, let who, _, _)? = acts.first else { return asked }
        return who.isEmpty ? title : "\(who): \(title)"
    }

    /// Where it did something, each app once.
    var apps: [String] {
        acts.reduce(into: []) { all, act in if case .step(_, _, let app, _) = act, !app.isEmpty, !all.contains(app) { all.append(app) } }
    }

    static func answer(_ yes: Bool?, _ how: Dive.Question.How?, call: Bool) -> String {
        guard let yes else { return "nobody answered" }
        let way = switch how {
        case .click: " with a click"
        case .voice: " by voice"
        case .text: call ? " in the call" : " by text"
        case nil: ""
        }
        return "you said \(yes ? "yes" : "no")\(way)"
    }

    /// All of it in a few sentences, to hear or to read on a phone.
    var told: String {
        var out: [String] = []
        let time = at.formatted(date: .omitted, time: .shortened), calendar = Calendar.current
        let day = calendar.isDateInToday(at) ? "At" : calendar.isDateInYesterday(at) ? "Yesterday at" : "On \(at.formatted(.dateTime.weekday(.wide).day().month(.wide))) at"
        let what = asked.count > 160 ? asked.prefix(160) + "…" : asked[...]
        switch from {
        case .mac: out.append("\(day) \(time) you asked: “\(what)”.")
        case .text: out.append("\(day) \(time) you texted: “\(what)”.")
        case .call: out.append("\(day) \(time) you asked in a call: “\(what)”.")
        case .routine: out.append("\(day) \(time) it was time for: “\(what)”.")
        case .app: break
        }
        let steps = acts.filter(\.isStep)
        let names = steps.compactMap { if case .step(let name, _, _, _) = $0 { name } else { nil } }
        if names.count > 4 {
            out.append("I took \(names.count) steps\(apps.isEmpty ? "" : " in \(apps.prefix(3).formatted(.list(type: .and)))"). The last one was: \(names[names.count - 1]).")
        } else if !names.isEmpty {
            out.append("I did this: \(names.joined(separator: ", ")).")
        }
        for case .step(let name, _, _, let why?) in steps.filter(\.failed).suffix(2) { out.append("“\(name)” did not work\(why.isEmpty ? "" : ": \(why)").") }
        for case .question(let title, let detail, _, let who, let yes, let how) in acts.filter({ !$0.isStep }).suffix(3) {
            let start = from == .app ? "\(day) \(time) \(who.isEmpty ? "I" : who) asked" : "I asked"
            out.append("\(start) “\(title)”\(detail.isEmpty || detail.count > 60 ? "" : " about “\(detail)”"), and \(Self.answer(yes, how, call: from == .call)).")
        }
        switch end {
        case .stopped: out.append("Then it was stopped.")
        case .left: out.append("Then you asked for something else.")
        case .failed: out.append(words.isEmpty ? "It did not work out." : "It did not work out: \(words)")
        case .done: if !words.isEmpty { out.append("At the end I said: \(words)") }
        case nil: out.append("It was not finished.")
        }
        return out.joined(separator: " ")
    }

    /// All of it, line by line, for a report about something that went wrong.
    var report: String {
        let from = [From.mac: "at the Mac", .text: "by text", .call: "in a call", .routine: "a routine", .app: "a question"][from]!
        var out = ["\(at.formatted(.iso8601.year().month().day().dateSeparator(.dash))) \(at.formatted(date: .omitted, time: .standard)), \(from)"]
        if !asked.isEmpty { out.append("Asked: \(asked)") }
        var n = 0
        for act in acts {
            switch act {
            case .step(let name, let text, let app, let why):
                n += 1
                out.append("\(n). \(name)\(app.isEmpty ? "" : " (\(app))")\(text.isEmpty || name.contains(text) ? "" : "\n   \(text)")\(why.map { $0.isEmpty ? "\n   Did not work" : $0 == Self.halted ? "\n   Stopped" : "\n   Did not work: \($0)" } ?? "")")
            case .question(let title, let detail, let about, let who, let yes, let how):
                let what = [detail, about].filter { !$0.isEmpty }.joined(separator: "; ")
                out.append("Question\(who.isEmpty ? "" : " of \(who)"): \(title)\(what.isEmpty ? "" : " \(what)")\n   \(Self.answer(yes, how, call: self.from == .call).capitalizedFirst)")
            }
        }
        let end = end.map { [End.done: "Done", .failed: "Did not work out", .stopped: "Stopped", .left: "Left for the next request"][$0]! } ?? "Not finished"
        out.append(words.isEmpty || words == "Stopped." ? end : "\(end): \(words)")
        return out.joined(separator: "\n")
    }

    /// Whether these words are somewhere in it.
    func has(_ text: String) -> Bool {
        let parts = acts.flatMap { act -> [String] in
            switch act {
            case .step(let name, let text, let app, let why): [name, text, app, why ?? ""]
            case .question(let title, let detail, let about, let who, _, _): [title, detail, about, who]
            }
        }
        return ([asked, words] + parts).contains { $0.localizedStandardContains(text) }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Hides what looks like a card number, a code, a key or a password. Nobody can know them all by their
/// looks, so it rather hides too much.
enum Mask {
    static let dots = "••••"

    /// The last group of each is what goes.
    private static let rules: [NSRegularExpression] = [
        // A password can be several words, so all of the sentence goes.
        #"(?i)(?:\bpass(?:word|code|phrase)|\bpasswort|\bkennwort|\bpwd|पासवर्ड)\b["”’]?\s+(?:is|hai|ist|है)\s+["“‘]?(.+?)(?=[.!?](?:\s|$)|\n|$)"#,
        // "DB_PASS=…"
        #"(?i)\b(?:\w+[_-])?(?:pass|passwd|password|pwd|secret|token|key|auth|credentials?)\s*=\s*["']?([^\s"']+)"#,
        // "The password is …", "token=…"
        #"(?i)\b(?:pass(?:word|code|phrase)|passwort|kennwort|pwd|secret|token|api[ _-]?key)\b["”’]?(?:\s+(?:is|hai|to|as)\s+|\s*[:=]\s*)["“‘]?(\S+)"#,
        // "Code 4 8 2 9", "PIN is 1234"
        #"(?i)(?<!error )(?<!status )(?<!zip )(?<!area )(?<!country )\b(?:password|passcode|pin|otp|cvv|cvc|code|key|token)\b\W{0,3}(?:(?:is|hai|to|number)\W{1,3})?((?:\d[ -]?){2,}\d|(?=[^\s\d]*\d)(?=\S*[A-Za-z])\S{5,})"#,
        // Cards and other long numbers, but no phone numbers with a plus.
        #"(?<![\d+])(\d(?:[ -]?\d){11,})"#,
        #"\b(\d{3}-\d{2}-\d{4})\b"#,
        // Keys.
        #"\b((?:sk|pk|rk|ghp|gho|ghs|github_pat|glpat|xox[abeprs]|ftk|AKIA|ASIA|AIza|ya29|eyJ|hf|npm|whsec)[-_A-Za-z0-9.]{12,})"#,
        #"([A-Za-z0-9_+/=-]*(?<![A-Za-z0-9])(?=[A-Za-z]*\d)(?=\d*[A-Za-z])[A-Za-z0-9]{16,}[A-Za-z0-9_+/=-]*)"#,
        // One word with small and large letters, digits and signs.
        #"(?<!\S)(?!\S*(?:://|@))(?=\S*[a-z])(?=\S*[A-Z])(?=\S*\d)(?=\S*[!#$%^&*?~])(\S{8,})(?!\S)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// Codes that come by text. They look like any other number.
    private static let numbers: [NSRegularExpression] = [
        #"(?<![\d+$€£₹.,])(\d{6,})(?![.,]?\d)"#,
        #"(?<![\d+$€£₹.,-])(?<!\d )(\d{3}[ -]\d{3})(?![ -]?\d)"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    static func hide(_ text: String, most: Int = 2000, numbers: Bool = true) -> String {
        // It is cut only after that, or the start of a number could stay.
        var out = String(text.prefix(most * 4))
        for rule in numbers ? rules + self.numbers : rules {
            for match in rule.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
                if let range = Range(match.range(at: 1), in: out), out[range] != dots { out.replaceSubrange(range, with: dots) }
            }
        }
        return out.count > most ? out.prefix(most) + "…" : out
    }

    /// An address without what comes after its path, where pages keep keys and names.
    static func hide(address: String) -> String {
        guard var url = URLComponents(string: address) else { return hide(address) }
        (url.query, url.fragment, url.user, url.password) = (nil, nil, nil, nil)
        return hide(url.string ?? "")
    }
}
