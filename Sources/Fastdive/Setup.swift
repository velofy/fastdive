import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// Watches the permissions while a window shows them. It also holds what the person does about
/// what Fastdive thinks with, for that window and for the control panel: it tries keys and
/// addresses, and switches.
@MainActor
@Observable
final class Setup {
    private(set) var hands = Rights.hands
    private(set) var eyes = Rights.eyes
    private(set) var ears = Voice.allowed
    private(set) var askedForEyes = false
    @ObservationIgnored private let dive: Dive
    @ObservationIgnored private var timer: Timer?
    /// The windows that show them now.
    @ObservationIgnored private var windows: Set<String> = []

    init(_ dive: Dive, ways: Ways? = nil) {
        (self.dive, self.ways) = (dive, ways ?? Ways())
        note()
    }

    var isWatching: Bool { timer != nil }

    func open(for window: String = "setup") {
        windows.insert(window)
        look()
        note()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func close(for window: String = "setup") {
        windows.remove(window)
        guard windows.isEmpty else { return }
        // A closed window keeps its view, which would look every two seconds for a program that never comes.
        awaited = []
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        hands = Rights.hands
        eyes = Rights.eyes
        ears = Voice.allowed
        if dive.link == .missing || dive.link == .signedOut { dive.recheck() }
    }

    func allowEyes() {
        askedForEyes = true
        Rights.askForEyes()
    }

    /// Runs a command where the person can see it.
    func terminal(_ command: String) {
        if let terminal = ways.terminal { return terminal(command) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Fastdive setup.command")
        try? "#!/bin/zsh -l\nclear\n\(command)\n".write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }

    /// macOS gives an app the right to see the screen only when the app starts.
    func reopen() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    // MARK: What there is to think with

    /// How it asks the companies, the keychain and this Mac. A test puts in its own.
    @MainActor
    struct Ways {
        /// The state of the one in use, instead of the real one.
        var link: Dive.Link?
        var terminal: ((String) -> Void)?
        /// How often it looks whether a program is there by now, in seconds.
        var beat = 2.0
        var program: @MainActor (Brain) async -> (state: ClaudeCode.State, means: String?) = { brain in await Task.detached { brain.check() }.value }
        var has: @MainActor (Brain) -> Bool = { !$0.lacksKey }
        var test: @MainActor (Brain, String) async -> String? = { await $0.test($1) }
        var save: @MainActor (String, Brain) -> Bool = { Keychain.own.save($0, as: $1.rawValue) }
        var remove: @MainActor (Brain) -> Void = { Keychain.own.remove($0.rawValue) }
        var offers: @MainActor (Brain) async -> [Model] = { await $0.offers() }
        /// Asks an address for its models, with this key, before anything of it is kept. `wrong` says why
        /// it can't be used.
        var ask: @MainActor (URL, String) async -> (models: [Model], wrong: String?) = { address, key in
            guard key.isEmpty, address == Elsewhere.host else { return await Elsewhere.ask(address, key: key) }
            // The one that is kept has its key already. Only that one gets it, so it has to be the same
            // still when macOS has asked the person about the key.
            let kept = await Task.detached { Keychain.own.read(Brain.other.rawValue) }.value ?? ""
            return await Elsewhere.ask(address, key: address == Elsewhere.host ? kept : "")
        }
        /// Programs with models that run on this Mac now.
        var near: @MainActor () async -> [Elsewhere.Program] = { await Elsewhere.near() }
        var keep: @MainActor (URL, Model, String) -> Bool = { Elsewhere.keep($0, model: $1, key: $2) }
        var forget: @MainActor () -> Void = { Elsewhere.forget() }
    }
    @ObservationIgnored private let ways: Ways

    enum State: Equatable {
        /// Fastdive thinks with it now, or is about to.
        case used, connecting
        /// It would work, if somebody chose it.
        case ready
        case lacksKey, badKey, lacksAddress, missing, signedOut, broken(String)
        /// Nobody has looked yet.
        case unknown

        var words: String {
            switch self {
            case .used: "In use"
            case .connecting: "Connecting…"
            case .ready: "Connected"
            case .lacksKey: "Needs a key"
            case .badKey: "Key refused"
            case .lacksAddress: "Needs an address"
            case .missing: "Not installed"
            case .signedOut: "Signed out"
            case .broken: "Does not start"
            case .unknown: ""
            }
        }
    }

    var brain: Brain { dive.brain }

    /// What a person calls it. An address goes by what is there.
    func name(of brain: Brain) -> String {
        if brain == .other, given.contains(brain), let host = Elsewhere.host { return Elsewhere.name(host) }
        return brain.name
    }

    func state(of brain: Brain) -> State {
        guard brain == dive.brain else {
            if brain.isProgram {
                switch programs[brain]?.state {
                case .ready: return .ready
                case .missing: return .missing
                case .signedOut: return .signedOut
                default: return .unknown
                }
            }
            return given.contains(brain) ? .ready : brain == .other ? .lacksAddress : .lacksKey
        }
        switch ways.link ?? dive.link {
        case .ready: return .used
        case .checking, .starting: return .connecting
        case .missing: return brain.isProgram ? .missing : brain == .other ? .lacksAddress : .lacksKey
        case .signedOut: return brain.isProgram ? .signedOut : .badKey
        case .offline(let why): return .broken(why)
        }
    }

    /// The programs that somebody has looked for, and those with a key or an address.
    private var programs: [Brain: (state: ClaudeCode.State, means: String?)] = [:]
    private(set) var given: Set<Brain> = []
    /// The programs to look for once more.
    @ObservationIgnored private var due: Set<Brain> = []
    /// Those that the person installs or signs in to in Terminal right now.
    @ObservationIgnored private var awaited: Set<Brain> = []

    /// Reads again what is there. This sends nothing anywhere.
    private func note() {
        given = Set(Brain.allCases.filter { !$0.isProgram && ways.has($0) })
        picks = Dictionary(uniqueKeysWithValues: Brain.allCases.map { ($0, $0.pick) })
    }

    /// Keeps the list right while somebody looks at it.
    func watch() async {
        note()
        lookAgain()
        while !Task.isCancelled {
            let looks = due.sorted { $0.rawValue < $1.rawValue }
            for brain in looks {
                let found = await ways.program(brain)
                programs[brain] = found
                if found.state == .ready { awaited.remove(brain) }
                if !awaited.contains(brain) { due.remove(brain) }
                if brain == dive.brain, found.state == .ready, [.missing, .signedOut].contains(dive.link) { dive.connect() }
            }
            if !looks.isEmpty { await seek() }
            try? await Task.sleep(for: .seconds(ways.beat))
        }
    }

    /// The person comes back, maybe from Terminal.
    func lookAgain() { due.formUnion(Brain.allCases.filter(\.isProgram)) }

    func install(_ brain: Brain) { expect(brain, brain.install) }
    func signIn(_ brain: Brain) { expect(brain, brain == dive.brain && programs[brain] == nil ? dive.signIn : brain.signIn(programs[brain]?.means)) }

    private func expect(_ brain: Brain, _ command: String) {
        awaited.insert(brain)
        due.insert(brain)
        terminal(command)
    }

    // MARK: Choosing

    /// What the person looks at. That alone sends nothing and switches nothing.
    private(set) var looking: Brain?
    /// The person has a key, and Fastdive finds out whose it is.
    private(set) var asking = false
    /// A key while the person pastes it. It is kept only when it works.
    var key = "" { didSet { if looking == .other, key != oldValue { doubt() } } }
    private(set) var trying = false
    /// What was wrong with the key or the address, and what went well.
    private(set) var problem: String?
    private(set) var news: String?
    /// The company that a key went to, if that is another one than the person looks at.
    private(set) var went: Brain?
    /// Counts what the person looks at and chooses, so that a late answer is not taken for a new one.
    @ObservationIgnored private var turn = 0

    func look(at brain: Brain?) {
        turn += 1
        (looking, asking, key, trying, problem, news, went) = (brain, false, "", false, nil, nil, nil)
        guard brain == .other else { return }
        address = Address.now
        Task { await seek() }
    }

    /// The person wants to paste a key, of whatever company.
    func ask() {
        look(at: nil)
        asking = true
    }

    /// Switches. From now on the words and the pictures go there.
    func think(with brain: Brain) {
        look(at: nil)
        dive.brain = brain
    }

    func retry() { dive.connect() }

    /// Whose key it is that the person pastes: what the key tells counts most.
    var owner: Brain? { Brain.whose(key.trimmingCharacters(in: .whitespacesAndNewlines)) ?? looking ?? (asking || dive.brain.isProgram ? nil : dive.brain) }

    /// Checks the key with its own company, and keeps it there. It switches to that company only if
    /// `switching` says so.
    func tryKey(switching: Bool = true) {
        let new = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trying, !new.isEmpty else { return }
        guard let brain = owner else {
            problem = "Fastdive can’t tell whose key this is. Choose the company above."
            return
        }
        turn += 1
        let (mine, chosen, aim) = (turn, dive.brain, looking)
        (trying, problem, news, went) = (true, nil, nil, nil)
        Task {
            let wrong = await ways.test(brain, new)
            guard mine == turn else { return }
            trying = false
            // The person chose another one in the meantime.
            guard chosen == dive.brain else { return }
            problem = wrong ?? (ways.save(new, brain) ? nil : "The keychain of this Mac did not take the key.")
            guard problem == nil else { return }
            note()
            offers[brain] = nil
            if switching || brain == chosen {
                look(at: nil)
                if brain == chosen { dive.reconnect() } else { dive.brain = brain }
            } else {
                look(at: aim)
                news = aim == brain ? "The key works." : "This is a key for \(brain.name), so it went there. It works."
                if aim != brain { went = brain }
            }
        }
    }

    func removeKey(of brain: Brain? = nil) {
        let brain = brain ?? dive.brain
        look(at: brain == dive.brain ? nil : brain)
        ways.remove(brain)
        offers[brain] = nil
        note()
        if brain == dive.brain { dive.reconnect() }
    }

    // MARK: An address

    /// An address of the person's own while they write it down.
    struct Address: Equatable {
        var host = "", model = "", sees = false
        /// What it offers. Nil until it has answered.
        var models: [Model]?

        var url: URL? { Elsewhere.read(host).address }
        /// The one that is kept.
        static var now: Address { Address(host: Elsewhere.host?.absoluteString ?? "", model: Brain.other.pick, sees: Elsewhere.sees) }
    }
    var address = Address() {
        didSet { if address.host != oldValue.host { doubt() } }
    }
    /// Those that run on this Mac now, less the one that is kept.
    private(set) var near: [Elsewhere.Program] = []

    /// It has answered, or it is the one that is kept already.
    var knowsAddress: Bool { address.models != nil || key.isEmpty && !address.host.isEmpty && address.url == Elsewhere.host }

    /// Where the words would go.
    var addressGoes: String { Elsewhere.goes(to: address.url, model: address.model, sees: address.url == nil || address.sees) }

    /// What another address or key got as an answer does not count for this one.
    private func doubt() {
        turn += 1
        (address.models, trying, problem, news) = (nil, false, nil, nil)
    }

    /// Looks on this Mac only.
    private func seek() async {
        let all = await ways.near()
        near = all.filter { $0.name != Elsewhere.host.map(Elsewhere.name) }
    }

    /// One that runs on this Mac. Its models are known already.
    func take(_ program: Elsewhere.Program) {
        look(at: .other)
        address = Address(host: program.address.absoluteString)
        answered(program.models)
    }

    /// Asks the address for its models. Nothing is kept yet.
    func tryAddress() {
        guard !trying else { return }
        let (url, wrong) = Elsewhere.read(address.host)
        guard let url else { return problem = wrong }
        turn += 1
        let (mine, key) = (turn, key.trimmingCharacters(in: .whitespacesAndNewlines))
        (trying, problem, news) = (true, nil, nil)
        Task {
            let (models, wrong) = await ways.ask(url, key)
            guard mine == turn else { return }
            (trying, problem) = (false, wrong)
            if wrong == nil { answered(models) }
        }
    }

    private func answered(_ models: [Model]) {
        // Ollama tells what its models can do, so a name that somebody writes down would not work either.
        if models.isEmpty, let url = address.url, Elsewhere.name(url) == "Ollama" {
            return problem = "Ollama has no model yet that can use tools, and Fastdive needs one. Get one there, and test again."
        }
        address.models = models
        if let now = models.first(where: { $0.id == address.model }) ?? models.first { choose(now) }
        news = switch models.count {
        case 0: "It answers. Write down which of its models to use."
        case 1: "It answers, and has one model."
        default: "It answers, and has \(models.count) models."
        }
    }

    /// One of the models of the address that the person writes down.
    func choose(_ model: Model) { (address.model, address.sees) = (model.id, model.sees) }

    /// Keeps the address, and thinks with it from now on.
    func useAddress() {
        guard knowsAddress, let url = address.url else { return tryAddress() }
        let id = address.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return problem = "It needs the name of a model." }
        let name = address.models?.first { $0.id == id }?.name ?? id
        guard ways.keep(url, Model(id, name, sees: address.sees), key.trimmingCharacters(in: .whitespacesAndNewlines)) else { return problem = "The keychain of this Mac did not take the key." }
        offers[.other] = address.models
        note()
        look(at: nil)
        if dive.brain == .other { dive.reconnect() } else { dive.brain = .other }
    }

    func forgetAddress() {
        ways.forget()
        offers[.other] = nil
        note()
        look(at: .other)
        if dive.brain == .other { dive.reconnect() }
    }

    // MARK: The model

    private var picks: [Brain: String] = [:]
    /// Models from the long list that somebody has seen.
    private var offers: [Brain: [Model]] = [:]
    let finder = Finder()

    /// The model in use.
    func model(of brain: Brain) -> Model {
        let id = picks[brain] ?? brain.pick
        return (brain.models + (offers[brain] ?? [])).first { $0.id == id } ?? Model(id, brain.model, sees: brain.sees)
    }

    /// Those that work well, and the one in use if it is another.
    func known(_ brain: Brain) -> [Model] {
        let now = model(of: brain)
        return brain.models + (now.id.isEmpty || brain.models.contains { $0.id == now.id } ? [] : [now])
    }

    func pick(_ model: Model, for brain: Brain) {
        guard model.id != brain.pick else { return }
        brain.choose(model)
        picks[brain] = brain.pick
        if brain == dive.brain { dive.reconnect() }
    }

    /// Asks the company for all of its models, those that work well first. Only the one in use is
    /// ever asked.
    func offers(of brain: Brain) async -> [Model] {
        guard brain == dive.brain else { return brain.models }
        let more = await ways.offers(brain)
        let all = brain.models + more.filter { new in !brain.models.contains { $0.id == new.id } }
        offers[brain] = all
        return all
    }
}

/// What Fastdive needs before it can work.
struct SetupView: View {
    let dive: Dive
    @Bindable var setup: Setup
    let done: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Mascot(dive: dive, height: 56, look: Self.look)
            Text("Say it, and it’s done").font(.system(size: 22, weight: .bold, design: .rounded))
            VStack(spacing: 0) {
                choice
                Divider()
                brain
                Divider()
                SpeaksView()
                Divider()
                row("Microphone", "To hear you. The sound stays on this Mac.", setup.ears) {
                    Button("Allow") { Voice.askToListen() }
                }
                Divider()
                row("Accessibility", "To read the controls, move the pointer and type.", setup.hands) {
                    Button("Allow") { Rights.askForHands() }
                }
                Divider()
                row("Screen Recording", setup.askedForEyes ? "Turn it on for Fastdive, then reopen Fastdive." : "To see what is on the screen when you ask.", setup.eyes) {
                    if setup.askedForEyes { Button("Reopen") { setup.reopen() } } else { Button("Allow") { setup.allowEyes() } }
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button(action: done) { Text("Start").frame(width: 150) }
                .buttonStyle(.borderedProminent)
                .tint(MainButton.color)
                .controlSize(.large)
                .disabled(!(dive.link == .ready && setup.hands && setup.eyes && setup.ears))
            Text("Say “Fastdive” and what you want. Escape always stops.")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(EdgeInsets(top: 24, leading: 28, bottom: 24, trailing: 28))
        .frame(width: 480)
    }

    /// Toward the pointer.
    private static func look() -> CGPoint {
        guard let window = NSApp.keyWindow?.frame else { return .zero }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: (mouse.x - window.midX) / 400, y: (window.maxY - 90 - mouse.y) / 400)
    }

    /// The common ways in. All others stand in the menu beside a key.
    private enum Way: String, CaseIterable { case code = "Claude Code", codex = "Codex", key = "A Key" }

    /// The one that the window is about, or nil while Fastdive has to find out by the key.
    private var shown: Brain? { setup.looking ?? (setup.asking ? nil : dive.brain) }
    private var way: Way { shown == .code ? .code : shown == .codex ? .codex : .key }

    private func go(_ way: Way) {
        switch way {
        case .code: setup.think(with: .code)
        case .codex: setup.think(with: .codex)
        case .key: if self.way != .key { setup.ask() }
        }
    }

    private var choice: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                title("Thinks with")
                Spacer(minLength: 8)
                if way == .key { company }
            }
            Picker("Thinks with", selection: Binding { way } set: { go($0) }) {
                ForEach(Way.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            detail(shown?.goes ?? "Your words and a picture of the screen go to the company of your key. You pay it for what you use.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    /// Whose key it is. Fastdive knows most of them by their first letters.
    private var company: some View {
        Picker("Company", selection: Binding { shown } set: { new in
            if let new { new == dive.brain ? setup.look(at: nil) : setup.look(at: new) } else { setup.ask() }
        }) {
            Text("Any company").tag(Brain?.none)
            Divider()
            ForEach(Brain.allCases.filter { !$0.isProgram && $0 != .other }, id: \.self) { Text($0.name).tag(Brain?.some($0)) }
            Divider()
            Text(Brain.other.name).tag(Brain?.some(.other))
        }
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
    }

    /// Whether the chosen one works, or what it lacks.
    @ViewBuilder private var brain: some View {
        let name = shown.map(setup.name) ?? "Your key", state = shown.map(setup.state) ?? .lacksKey
        if shown == .other { address(state) } else { needs(name, state) }
    }

    /// An address needs more room than this window has, so its form opens beside it.
    private func address(_ state: Setup.State) -> some View {
        let model = setup.model(of: .other).name
        let more = state == .used ? "Connected, with \(model)." : "A model on this Mac, or any other API that works like that of OpenAI."
        return row(setup.name(of: .other), more, state == .used, stays: true) {
            Button(state == .lacksAddress ? "Set Up" : "Change") { setup.look(at: .other) }
                .popover(isPresented: Binding { setup.looking == .other } set: { if !$0, setup.looking == .other { setup.look(at: nil) } }, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 12) {
                        detail(setup.addressGoes)
                        AddressForm(setup: setup)
                    }
                    .padding(16)
                    .frame(width: 440)
                }
        }
    }

    @ViewBuilder private func needs(_ name: String, _ state: Setup.State) -> some View {
        switch state {
        case .used:
            row(name, "Connected, with \(setup.model(of: dive.brain).name).", true, stays: !dive.brain.isProgram) {
                Button("Remove Key") { setup.removeKey() }
            }
        case .connecting, .unknown:
            row(name, "Connecting…", false) { ProgressView().controlSize(.small) }
        case .ready:
            row(name, "Its key is on this Mac.", false) { Button("Use It") { shown.map(setup.think) } }
        case .missing:
            row(name, "Not on this Mac yet. This installs it, in Terminal.", false) { Button("Install") { setup.install(dive.brain) } }
        case .signedOut:
            row(name, "Sign in with your own account, in Terminal.", false) { Button("Sign In") { setup.signIn(dive.brain) } }
        case .broken(let why):
            row(name, why.isEmpty ? "It does not start." : why, false) { Button("Try Again") { setup.retry() } }
        case .lacksKey, .badKey, .lacksAddress:
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                mark(false)
                VStack(alignment: .leading, spacing: 8) {
                    title(name)
                    BrainKeyField(setup: setup, brain: shown, switching: true)
                }
            }
            .padding(14)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold, design: .rounded))
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, design: .rounded))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func mark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 19))
            .foregroundStyle(on ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            .accessibilityLabel(on ? "Done" : "Not done yet")
    }

    /// The button goes when the thing is done, unless it stays.
    private func row(_ name: String, _ more: String, _ on: Bool, stays: Bool = false, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 12) {
            mark(on)
            VStack(alignment: .leading, spacing: 2) {
                title(name)
                detail(more)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if !on || stays { action().fixedSize() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
