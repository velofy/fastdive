import AppKit
import FastdiveKit
import Observation

/// How the person wants things done, in their own words: "Use Apple Mail for email". They write them in
/// the control panel, or say them after its name at the Mac. Every model hears them once in a session.
///
/// They are wishes. What asks first is decided without them, and one that would change that is not
/// kept. `Dive` gives this nothing from a caller, and there is no tool for it, so no page and no model
/// can add one.
@MainActor
final class Ways: Feature {
    /// Why a line is not kept, for the person.
    enum Problem: Equatable {
        case never(Wants.No), long, full, vague

        func words(_ hindi: Bool = false) -> String {
            switch self {
            case .never(.asks): hindi ? "भेजने, पैसे देने या मिटाने से पहले हमेशा पूछा जाएगा। यह बंद नहीं होता।" : "I always ask before I send, pay or delete. Nothing turns that off."
            case .never(.secret): hindi ? "पासवर्ड और कार्ड नंबर यहाँ नहीं रखे जाते। वे आप खुद लिखें।" : "I never keep passwords or card numbers. You type those yourself."
            case .long: hindi ? "यह बहुत लंबा है। एक छोटे वाक्य में बोलो।" : "That’s too long for me. One short sentence is best."
            case .full: hindi ? "बारह हो गए हैं। पहले एक हटाओ।" : "There are twelve already. Remove one first."
            case .vague: hindi ? "उसका नाम भी बोलो, ताकि बाद में भी साफ़ रहे।" : "Say its name too, so that I still know tomorrow which one you mean."
            }
        }
    }

    /// What stands in the fields of the control panel, and is not kept yet.
    @MainActor
    @Observable
    final class Draft {
        var new = ""
        var problem: Problem?
        /// The lines that the person writes anew, and those that can't be kept so.
        var changed: [String: String] = [:]
        var wrong: [String: Problem] = [:]

        func clear() { (new, problem, changed, wrong) = ("", nil, [:], [:]) }
    }

    let draft = Draft()
    @Live private(set) var lines: [String]
    private let dive: Dive
    private let store: UserDefaults
    private let browser: () -> String
    private let open: (Controls.Pane?) -> Void
    /// The one that was said last, for "forget that".
    private var latest: (line: String, at: Date)?
    private static let key = "ways"

    /// `browser` is the name of the app that opens web pages, and `open` shows the control panel.
    init(_ dive: Dive, store: UserDefaults = .standard, browser: @escaping () -> String = Ways.browser, open: @escaping (Controls.Pane?) -> Void = { _ in }) {
        (self.dive, self.store, self.browser, self.open) = (dive, store, browser, open)
        lines = Array((store.stringArray(forKey: Self.key) ?? []).prefix(Wants.most))
        tell()
        dive.takers.append { [unowned self] in take($0) }
    }

    /// A clean slate, like all other settings.
    func reset() {
        draft.clear()
        keep([])
    }

    // MARK: Keeping them

    /// Adds a line. The answer is why it can't, if so.
    @discardableResult
    func add(_ text: String) -> Problem? {
        let line = Self.tidy(text)
        guard !line.isEmpty, !lines.contains(where: { Self.like($0) == Self.like(line) }) else { return nil }
        if let problem = Self.problem(line) { return problem }
        guard lines.count < Wants.most else { return .full }
        keep(lines + [line])
        return nil
    }

    /// Writes one anew. Without words it is gone.
    @discardableResult
    func change(_ old: String, to text: String) -> Problem? {
        guard let i = lines.firstIndex(of: old) else { return nil }
        let line = Self.tidy(text)
        if line.isEmpty || lines.enumerated().contains(where: { $0.offset != i && Self.like($0.element) == Self.like(line) }) { return remove(old) }
        if let problem = Self.problem(line) { return problem }
        var new = lines
        new[i] = line
        keep(new)
        return nil
    }

    @discardableResult
    func remove(_ line: String) -> Problem? {
        keep(lines.filter { $0 != line })
        return nil
    }

    /// Adds what stands in the field for a new one.
    func addNew() {
        draft.problem = add(draft.new)
        if draft.problem == nil { draft.new = "" }
    }

    /// Keeps a line as the person wrote it anew. One that can't be kept stays in its field, with the reason.
    func keep(_ line: String) {
        guard let new = draft.changed[line] else { return }
        draft.wrong[line] = change(line, to: new)
        if draft.wrong[line] == nil { draft.changed[line] = nil }
    }

    private func keep(_ new: [String]) {
        guard new != lines else { return }
        lines = new
        if new.isEmpty { store.removeObject(forKey: Self.key) } else { store.set(new, forKey: Self.key) }
        tell()
    }

    private func tell() { dive.wants(lines, browser: browser()) }

    private static func problem(_ line: String) -> Problem? { Wants.weigh(line).map(Problem.never) ?? (line.count > Wants.long ? .long : nil) }
    private static func tidy(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private static func like(_ line: String) -> String { line.lowercased().filter { $0.isLetter || $0.isNumber } }

    nonisolated static func browser() -> String {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://velofy.co")!)?.deletingPathExtension().lastPathComponent ?? ""
    }

    // MARK: By voice

    private func take(_ text: String) -> Bool {
        guard let said = Wants.read(text, lines: lines) else { return false }
        let hindi = Talk.isHindi(text) || text.unicodeScalars.contains { (0x900...0x97f).contains($0.value) }
        let undo = latest.flatMap { Date().timeIntervalSince($0.at) < 120 && lines.contains($0.line) ? $0.line : nil }
        if said == .that, undo == nil { return false }
        // Without its name, it can be talk between people, or a film.
        guard dive.called || said == .that && !dive.isShared else { return false }
        guard !dive.isShared else {
            dive.finish(hindi ? "अभी और लोग भी सुनाई दे सकते हैं। इसे control panel में लिखो, Your Instructions के नीचे।" : "Others can be heard right now. Write it in the Control Panel, under Your Instructions.", ok: false)
            return true
        }
        switch said {
        case .add(let line):
            if let problem = add(line) { return no(problem, hindi) }
            latest = (Self.tidy(line), Date())
            dive.finish(hindi ? "ठीक है, आगे से: \(line)।" : "Okay, from now on: \(line).")
        case .never(let why): return no(.never(why), hindi)
        case .vague: return no(.vague, hindi)
        case .long: return no(.long, hindi)
        case .tell where lines.isEmpty:
            dive.finish(hindi ? "अभी कोई नहीं है। जैसे बोलो: Fastdive, आगे से Chrome use करो।" : "You have none yet. Say, for example: Fastdive, from now on use Apple Mail for email.")
        case .tell where lines.count <= 5:
            dive.finish((hindi ? "आपने कहा है: " : "You told me: ") + lines.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " "))
        case .tell, .show:
            open(.ways)
            dive.finish(hindi ? "यह रहे।" : "Here they are.")
        case .that: forget(undo ?? "", hindi)
        case .forget(let all) where all.count == 1: forget(lines[all[0]], hindi)
        case .forget(let all):
            if !lines.isEmpty { open(.ways) }
            let none = lines.isEmpty ? "You have no instructions." : "None of your instructions fits that. Here they are."
            dive.finish(all.isEmpty ? hindi ? "ऐसा कोई instruction नहीं है।" : none : hindi ? "एक से ज़्यादा मिले। यहाँ चुनो।" : "More than one fits that. Pick it here.", ok: false)
        case .all where lines.isEmpty: dive.finish(hindi ? "अभी कोई नहीं है।" : "You have none.")
        case .all:
            dive.finish("")
            clear()
        }
        return true
    }

    private func no(_ problem: Problem, _ hindi: Bool) -> Bool {
        dive.finish(problem.words(hindi), ok: false)
        return true
    }

    private func forget(_ line: String, _ hindi: Bool) {
        remove(line)
        latest = nil
        dive.finish(hindi ? "ठीक है, यह अब नहीं: \(line)।" : "Okay, I’ll forget this one: \(line).")
    }

    /// All at once is a lot to write again, so it asks.
    private func clear() {
        let all = lines
        Task {
            guard await dive.ask(.init(title: "Forget all your instructions?", detail: all.joined(separator: "\n"), grave: false)) == true else { return }
            // What was added in the meantime stays.
            keep(lines.filter { !all.contains($0) })
            dive.announce("Okay, they’re gone.")
        }
    }
}
