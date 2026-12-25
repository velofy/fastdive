import AppKit
import FastdiveKit

/// Questions of other apps on the screen, which the person can answer aloud, and the places where
/// Fastdive asks before every step.
@MainActor
final class Prompts: Feature {
    /// The Mac, as far as this needs it. A test plays it.
    struct Mac {
        struct App: Equatable { let pid: pid_t, bundle: String, name: String }
        var front: @MainActor () -> App?
        var read: @Sendable (pid_t) async -> Dialog? = { Dialog(front: $0) }
        var press: @Sendable (Dialog, Int) async -> Bool = { $0.press($1) }
        /// The site that the browser in front shows.
        var site: @MainActor () -> String? = { nil }
        var inCall: @MainActor () -> Bool = { Room.isInCall }
    }

    private let dive: Dive
    private let mac: Mac
    private let store: UserDefaults
    private let stir = Stir()
    /// The person can be asked already.
    private var begun = false
    /// It works for somebody at the Mac. What it has done can still bring up a dialog a while after.
    private var working = false
    private var until = Date.distantPast
    private let after: Double
    private var looking: Task<Void, Never>?
    private var ending: Task<Void, Never>?
    /// The dialog that the person is being asked about.
    private var open: (dialog: Dialog, task: Task<Void, Never>)?
    /// One that needs no question: it was there before, or the person has answered.
    private var known: (dialog: Dialog, pid: pid_t)?
    /// How often a dialog changed while the person was being asked. Some never rest.
    private var changes = 0
    /// Counts what was changed here, for those who show it.
    @Live private var edits = 0

    init(_ dive: Dive, mac: Mac? = nil, store: UserDefaults = .standard, after: Double = 60) {
        (self.dive, self.store, self.after) = (dive, store, after)
        self.mac = mac ?? Mac(front: { [unowned dive] in
            dive.front.map { Mac.App(pid: $0.processIdentifier, bundle: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "") }
        }, site: { [unowned dive] in dive.front.flatMap(Site.name) })
        stir.onStir = { [unowned self] in soon() }
        tell()
        dive.takers.append { [unowned self] in take($0) }
        dive.onNote.append { [unowned self] note in
            switch note {
            case .asked(_, let remote): work(began: !remote)
            case .done(let text, _): ended(text)
            case .aside: ended("")
            default: break
            }
        }
    }

    func begin() {
        guard !begun else { return }
        begun = true
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wanted || self.open != nil else { return }
                self.tend()
                self.soon()
            }
        }
        tend()
    }

    var offers: [Offer] {
        _ = edits
        let read = Offer("Read Dialogs to Me", .turns(reads) { [unowned self] in reads.toggle() })
            .with { $0.more = "Each one that asks something, and it presses what you answer. Off, it does so only around its own work." }
        let here = place.map { place in
            Offer("Always Ask in \(place.name)", .turns(asks(in: place)) { [unowned self] in ask(in: place, !asks(in: place)) }).with { $0.place = .menu }
        }
        let gone = { [unowned self] (saved: String, name: String, key: String) in
            Offer(name, .does { [unowned self] in self.forget(saved, key) }).with { ($0.short, $0.key) = ("Remove", key + saved) }
        }
        let all = apps.map { gone($0, Self.name(of: $0), "askApps") } + sites.map { gone($0, $0, "askSites") }
        let none = Offer("Nowhere Yet").with { $0.more = "Say “Fastdive, always ask in this app”, or “on this site”." }
        let places = Offer("Always Ask In", .holds(all.isEmpty ? [none] : all)).with { ($0.more, $0.place, $0.isSafety) = ("It asks before each step there, not only the risky ones.", .panel, true) }
        return [read, here, places].compactMap(\.self)
    }

    func reset() {
        reads = false
        for key in ["askApps", "askSites"] { store.removeObject(forKey: key) }
        tell()
    }

    private static func name(of bundle: String) -> String {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return bundle }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    private func forget(_ saved: String, _ key: String) {
        store.set(store.stringArray(forKey: key)?.filter { $0 != saved }, forKey: key)
        tell()
    }

    // MARK: Dialogs

    /// Reads every dialog that asks something, and not only those that come up around its own work.
    var reads: Bool {
        get { store.bool(forKey: "readsDialogs") }
        set {
            store.set(newValue, forKey: "readsDialogs")
            edits += 1
            tend()
            if newValue { soon() } else if !wanted { withdraw() }
        }
    }

    private var wanted: Bool { begun && (reads || working || Date() < until) }

    /// Listens to the app in front for as long as there is something to notice.
    private func tend() { stir.follow(wanted ? mac.front().map(\.pid) : nil) }

    private func work(began mine: Bool) {
        // The person says something else first, so the question comes back after that.
        let waits = open != nil
        withdraw()
        ending?.cancel()
        (working, until) = (mine, .distantPast)
        tend()
        guard mine, !waits, !reads, let app = mac.front(), Choice.mayRead(app.bundle) else { return }
        // What is there already did not come up because of this.
        Task {
            if let there = await Task.detached(operation: { [mac] in await mac.read(app.pid) }).value { known = (there, app.pid) }
        }
    }

    private func ended(_ text: String) {
        guard working else { return }
        working = false
        until = Date() + after
        tend()
        ending = Task {
            try? await Task.sleep(for: .seconds(after))
            if !Task.isCancelled { tend() }
        }
        // Claude has seen the dialog, and asks about it in its own words.
        soon(knows: text.hasSuffix("?"))
    }

    /// Looks once the app has come to rest.
    private func soon(knows: Bool = false) {
        guard wanted || open != nil else { return }
        looking?.cancel()
        looking = Task {
            try? await Task.sleep(for: .seconds(0.25))
            if !Task.isCancelled { await look(knows: knows) }
        }
    }

    private func look(knows: Bool = false) async {
        guard wanted || open != nil, dive.caller == nil, !mac.inCall(), let app = mac.front(), Choice.mayRead(app.bundle) else { return withdraw() }
        let found = await Task.detached { [mac] in await mac.read(app.pid) }.value
        guard mac.front() == app, !Task.isCancelled else { return }
        guard let found, found.asks, let choice = Choice(app: app.bundle, text: found.text, names: found.names) else {
            withdraw()
            if found == nil {
                changes = 0
                if known?.pid == app.pid { known = nil }
            }
            return
        }
        if let open {
            if open.dialog.isSame(found) { return }
            withdraw()
            changes += 1
        }
        // While it works, Claude sees the dialog itself.
        guard !working, changes < 3, known?.dialog.isSame(found) != true else { return }
        if knows { return known = (found, app.pid) }
        ask(found, choice, app)
    }

    private func ask(_ dialog: Dialog, _ choice: Choice, _ app: Mac.App) {
        let yes = dialog.names[choice.yes], no = choice.no.map { dialog.names[$0] }
        let long = dialog.text.count > 220
        let words = long ? "\(dialog.text.prefix(200))… There is more on the screen." : dialog.text
        let task = Task {
            // The person may answer with the mouse, and not every app says that its dialog is gone.
            let watch = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(0.6))
                    if !Task.isCancelled { await look() }
                }
            }
            defer { watch.cancel() }
            let answer = await dive.ask(.init(title: "Press “\(yes)”?", detail: dialog.text, about: no.map { "No presses “\($0)”." } ?? "", who: app.name, grave: choice.grave || long,
                                              aloud: "\(app.name) asks: \(words) Should I press \(yes)?"))
            guard !Task.isCancelled else { return }
            open = nil
            known = (dialog, app.pid)
            guard let answer, let button = answer ? choice.yes : choice.no else { return }
            await press(button, of: dialog, in: app)
        }
        open = (dialog, task)
    }

    /// Presses the button only if the person was asked about just this dialog. Else they are asked again.
    private func press(_ button: Int, of dialog: Dialog, in app: Mac.App) async {
        let now = await Task.detached { [mac] in await mac.read(app.pid) }.value
        guard mac.front() == app, let now, now.isSame(dialog) else {
            known = nil
            return soon()
        }
        let pressed = await Task.detached { [mac] in await mac.press(now, button) }.value
        try? await Task.sleep(for: .seconds(0.8))
        let left = await Task.detached { [mac] in await mac.read(app.pid) }.value
        if !pressed || left?.isSame(dialog) == true { dive.announce("I pressed \(dialog.names[button]), but it’s still there.") }
    }

    /// Takes the question away, because there is nothing left to answer.
    private func withdraw() {
        open?.task.cancel()
        open = nil
    }

    // MARK: Places

    /// An app or a site.
    private struct Place { let name: String, bundle: String, site: String? }

    /// Where the person is now. A browser is all of its sites, so there it is about the one in the window.
    private var place: Place? {
        guard let app = mac.front(), !app.bundle.isEmpty else { return nil }
        // Pages of the browser itself have no host.
        let site = mac.site().flatMap { $0.hasSuffix(":") ? nil : $0 }
        return Place(name: site ?? app.name, bundle: app.bundle, site: site)
    }

    private var apps: [String] { store.stringArray(forKey: "askApps") ?? [] }
    private var sites: [String] { store.stringArray(forKey: "askSites") ?? [] }

    private func tell() {
        edits += 1
        dive.ask(in: apps, sites: sites)
    }

    private func fits(_ saved: String, _ site: String) -> Bool { site == saved || site.hasSuffix("." + saved) }

    private func asks(in place: Place) -> Bool {
        apps.contains(place.bundle) || place.site.map { site in sites.contains { fits($0, site) } } ?? false
    }

    private func ask(in place: Place, _ on: Bool) {
        if !on {
            store.set(apps.filter { $0 != place.bundle }, forKey: "askApps")
            store.set(sites.filter { saved in place.site.map { !fits(saved, $0) } ?? true }, forKey: "askSites")
        } else if let site = place.site {
            store.set(sites + [site], forKey: "askSites")
        } else {
            store.set(apps + [place.bundle], forKey: "askApps")
        }
        tell()
    }

    /// "Always ask in this app". `Dive` gives it only what somebody at the Mac says, so nobody can
    /// turn it off from elsewhere.
    private func take(_ text: String) -> Bool {
        guard let on = Talk.strict(text), let place else { return false }
        if asks(in: place) != on { ask(in: place, on) }
        dive.finish(on ? "Okay. In \(place.name) I ask before every step." : "Okay. In \(place.name) I only ask when it matters.")
        return true
    }
}
