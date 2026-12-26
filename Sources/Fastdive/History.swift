import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// What Fastdive did, for the person to read later. It stays on this Mac, in one file.
@MainActor
@Observable
final class History: Feature {
    let ledger: Ledger
    /// Whether it keeps anything.
    var on: Bool {
        didSet {
            store.set(on, forKey: "history")
            if !on { (now, before) = (nil, nil) }
        }
    }
    /// The request that runs.
    private(set) var now: Deed?

    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private let store: UserDefaults
    /// The request that the person spoke into, which can go on.
    @ObservationIgnored private var before: Deed?
    /// They only ask what it did, which is nothing to keep.
    @ObservationIgnored private var aside = false
    /// Its question that waits for an answer, by number.
    @ObservationIgnored private var asking: Int?
    /// The same for questions of other parts of the app. They can go and come back.
    @ObservationIgnored private var others: [Int: Deed] = [:]
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private let browsing = Browsing()
    /// Shows the window. A test has none.
    @ObservationIgnored lazy var open: () -> Void = { [unowned self] in show() }

    /// Steps of one request that are kept.
    private static let most = 300

    convenience init(_ dive: Dive) {
        self.init(dive, in: URL.applicationSupportDirectory.appending(path: "Fastdive/history.jsonl"), store: .standard)
    }

    init(_ dive: Dive, in file: URL, store: UserDefaults) {
        (self.dive, self.store) = (dive, store)
        ledger = Ledger(file)
        on = store.object(forKey: "history") as? Bool ?? true
        dive.onNote.append { [weak self] in self?.take($0) }
        dive.onQuestion.append { [weak self] in self?.take($0) }
        dive.takers.append { [weak self] text in
            guard let self, on, Talk.report(text) == .past else { return false }
            dive.finish(recent(1))
            open()
            return true
        }
    }

    var offers: [Offer] {
        [Offer("What It Did…", .does { [unowned self] in open() }).with { $0.more = "Every request with its steps, its questions and your answers. Say “undo that” to take back the last one." },
         Offer("Keep a History", .turns(on) { [unowned self] in on.toggle() }).with { $0.more = "It stays on this Mac, for up to 30 days. Off, nothing new is kept." }]
    }

    func begin() {
        Task { [weak self] in
            // Also when nobody asks for anything for a month.
            while let self {
                ledger.prune()
                try? await Task.sleep(for: .seconds(86400))
            }
        }
    }

    /// The last requests in a few plain sentences each, for the voice or a text to a phone. The newest comes first.
    func recent(_ count: Int = 1) -> String {
        guard on || !ledger.deeds.isEmpty else { return "I don’t keep a history. You can turn it on in my menu." }
        let last = ledger.deeds.suffix(max(count, 1)).reversed().map(\.told)
        return last.isEmpty ? "Nothing yet. Ask me for something first." : last.joined(separator: "\n\n")
    }

    func clear() {
        ledger.clear()
        (now, before, others) = (nil, nil, [:])
    }

    // MARK: What happens

    private func keep(_ deed: Deed?) {
        if let deed { ledger.put(deed) }
    }

    private func take(_ note: Dive.Note) {
        guard on else { return }
        switch note {
        case .asked(let text, _):
            aside = dive.caller == nil && Talk.report(text) == .past
            if aside { return }
            before = nil
            if var old = now, old.end == nil {
                // Nobody told that it is over. At the Mac it goes on with the new words.
                old.end = old.from == .mac ? .left : .stopped
                keep(old)
                if old.from == .mac { before = old }
            }
            let from: Deed.From = switch dive.caller {
            case nil: .mac
            case let caller? where caller.here: .routine
            case is Phone: .text
            default: .call
            }
            (now, asking) = (Deed(from: from, asked: Mask.hide(text)), nil)
            keep(now)
        case .step(let name, let app, let why):
            // What an undo puts back was never said or typed here, so it is not kept.
            let step = dive.latest?.back == true ? nil : dive.latest
            // Words that wait for the person's yes are here already, but what is typed is here only once it is.
            let text = switch step?.verb {
            case "type": Mask.hide(step?.text ?? "")
            case "open_url": Mask.hide(address: step?.text ?? "")
            default: ""
            }
            // The name of the step has the start of what it typed, and a start cannot be known by its looks.
            let label = step?.verb == "type" ? "Type “\(text.prefix(28))\(text.count > 28 ? "…" : "")”" : Mask.hide(name, most: 200)
            add(.step(label, text: text, app: app, why: why.map { Mask.hide($0, most: 300) }))
        case .answered(let q, let yes):
            if q.outside {
                guard var deed = others.removeValue(forKey: q.n) else { return }
                deed.acts = [Self.act(q, yes)]
                deed.end = .done
                keep(deed)
            } else if asking == q.n {
                asking = nil
                now?.acts.removeLast()
                add(Self.act(q, yes))
            }
        case .done(let text, let ok):
            if aside { return aside = false }
            goOn()
            guard now?.end == nil else { return }
            now?.words = Mask.hide(dive.shown(text))
            now?.end = !ok ? .failed : text == "Stopped." ? .stopped : .done
            asking = nil
            keep(now)
        case .aside:
            if aside { return aside = false }
            if let now, now.end == nil { ledger.drop(now.id) }
            (now, asking) = (nil, nil)
        }
    }

    private func add(_ act: Deed.Act) {
        // The last step of a request that was stopped comes after its end.
        if case .step(_, _, _, Deed.halted?) = act {} else { goOn() }
        guard now != nil, now!.acts.count < Self.most else { return }
        now?.acts.append(act)
        keep(now)
    }

    /// Another part of the app has answered what the person said in between, so this is about the request before that.
    private func goOn() {
        guard now?.end != nil, before != nil else { return }
        (now, before) = (before, nil)
        now?.end = nil
    }

    /// A question comes up. It is kept before there is an answer, because there may never be one.
    private func take(_ q: Dive.Question?) {
        // The practice of the tour is nothing that it did.
        guard on, let q, q.who != Script.practice else { return }
        if q.outside {
            guard others[q.n] == nil else { return }
            let deed = Deed(from: .app, acts: [Self.act(q, nil)])
            others[q.n] = deed
            keep(deed)
        } else if asking != q.n {
            asking = q.n
            add(Self.act(q, nil))
        }
    }

    private static func act(_ q: Dive.Question, _ yes: Bool?) -> Deed.Act {
        .question(Mask.hide(q.title, most: 300), detail: Mask.hide(q.detail), about: Mask.hide(q.about, most: 300), who: q.who, yes: yes, how: q.how)
    }

    // MARK: The window

    private func show() {
        if window == nil {
            if NSApp.mainMenu == nil { NSApp.mainMenu = (NSApp.delegate as? AppDelegate)?.editing() }
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "What It Did"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 440, height: 360)
            w.contentViewController = NSHostingController(rootView: HistoryView(history: self, browsing: browsing))
            w.setContentSize(NSSize(width: 560, height: 620))
            w.center()
            window = w
        }
        ledger.prune()
        if window?.isVisible != true { browsing.open(ledger.deeds.last) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
