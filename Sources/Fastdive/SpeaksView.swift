import AppKit
import FastdiveKit
import Observation
import SwiftUI

/// What the person chooses to hear. A key is kept only when it works.
@MainActor
@Observable
final class Speaks {
    static let own = Speaks()

    private(set) var tongue = Tongue.chosen
    private(set) var voice = Tongue.chosen.voice
    /// The voices to choose from.
    private(set) var voices: [(id: String, name: String)] = []
    /// The keychain entry with the key in use.
    private(set) var entry: String?
    /// The person looks at the choice.
    var open = false
    /// Another one than that in use, to look at. That changes nothing yet.
    private(set) var looking: Tongue?
    /// Those that can speak at once: the one of this Mac, and each with a key.
    private(set) var ready: Set<Tongue> = [.natural]
    var key = ""
    private(set) var trying = false
    private(set) var problem: String?
    /// The natural voice, and whether it is here.
    private let model = Natural.own
    var pack: Pack { model.pack }
    var lacksPack: Bool { tongue == .natural && pack.state != .here }

    /// Why Fastdive was silent last time.
    var trouble: Trouble? { Mouth.here?.narrator.trouble }
    /// Its key is missing, or no good.
    var lacksKey: Bool { tongue.needsKey && (entry == nil || trouble == .key || trouble == .shut) }

    /// The choice in a line, or what is wrong with it.
    var state: String {
        if tongue == .natural { return natural }
        if lacksKey { return "\(tongue.name) needs a key. Until then you can only read the answers." }
        if let trouble { return "You could only read the last answer. \(trouble.words(tongue.name))" }
        return "A voice from \(tongue.name), with your own key."
    }

    /// The one that the person sees, in use or not, and whether it wants a key first.
    var shown: Tongue { looking ?? tongue }
    var asksKey: Bool { looking.map { !ready.contains($0) } ?? lacksKey }

    /// Looks at another one, or goes back to the one in use.
    func look(at new: Tongue?) {
        guard new != looking else { return }
        (looking, key, problem) = (new == tongue ? nil : new, "", nil)
        if new != nil { look() }
    }

    private var natural: String {
        let what = "its voice, \(pack.megabytes) MB, from Hugging Face", until = "Until then you can read its answers."
        switch pack.state {
        case .away: return comes ? "When you press Start, Fastdive gets \(what). \(until)" : "Its voice isn’t on this Mac, so you can only read its answers. You can get \(what)."
        case .coming(let percent): return "Getting \(what). \(percent)% is here. \(until)"
        case .waiting: return "Waiting to get \(what). Your Mac is offline, or its network has a data limit. \(until)"
        case .late(let why): return "Could not get \(what) yet (\(why)). Fastdive tries again by itself. \(until)"
        case .here: break
        }
        if model.broken { return "Its voice does not run on this Mac, so you can only read its answers. You can choose another one." }
        if model.settling { return "Your Mac makes the voice ready. This takes about half a minute, once." }
        if trouble == .foreign { return "It could not say the last answer, because it does not know that language yet." }
        if trouble != nil { return "The voice had a problem, so you could only read the last answer. It comes back by itself." }
        return "One natural voice for all languages. It runs on this Mac, for free."
    }

    /// The natural voice comes by itself, unless the person did not want it.
    private var comes: Bool { tongue == .natural && !pack.unwanted }

    func fetch() { if comes { pack.start() } }

    // MARK: Female or male

    /// How the voice in use sounds.
    var side: Gender? { tongue.gender(of: voice) }
    /// The voices of one kind. With nil, those whose company doesn’t say how they sound.
    func voices(_ side: Gender?) -> [(id: String, name: String)] { voices.filter { tongue.gender(of: $0.id) == side } }
    /// The company says which of its voices are female and which are male.
    var hasSides: Bool { Gender.allCases.allSatisfy { tongue.voice($0) != nil } }

    /// Speaks with a voice of the other kind: the one from before, or the first one.
    @discardableResult
    func take(_ side: Gender) -> Bool {
        if voices.isEmpty { look() }
        guard let id = tongue.voice(side) else { return false }
        if id != voice { change(to: id) }
        return true
    }

    /// Takes the voice after the one in use, of the same kind if the person asks for no other.
    @discardableResult
    func next(_ side: Gender? = nil) -> Bool {
        if voices.isEmpty { look() }
        if let side, side != self.side { return take(side) }
        let same = voices(self.side), all = same.count > 1 ? same : voices
        guard all.count > 1, let i = all.firstIndex(where: { $0.id == voice }) else { return false }
        change(to: all[(i + 1) % all.count].id)
        return true
    }

    private func change(to id: String) {
        tongue.voice = id
        (entry, voice) = (find(tongue), id)
        wake()
    }

    func look() {
        ready = Set(Tongue.allCases.filter { !$0.needsKey || find($0) != nil })
        (entry, voice) = (find(tongue), tongue.voice)
        voices = tongue.voices
        if !voices.contains(where: { $0.id == voice }) {
            // It is one that the person made.
            if tongue == .elevenlabs { voices.append((voice, "Your own voice")) } else { voice = voices.first?.id ?? "" }
        }
        let now = tongue
        Task {
            let saved = await saved(now)
            if tongue == now, !saved.isEmpty { voices = now.voices + saved }
        }
    }

    /// Who has a female voice gets one of the other company too, unless they picked another one there.
    func speak(with new: Tongue) {
        if tongue.isPicked, !new.isPicked, let side, let id = new.voice(side) { new.voice = id }
        Tongue.chosen = new
        if new == .natural { pack.start() } else { pack.drop() }
        (tongue, looking, key, problem) = (new, nil, "", nil)
        use()
    }

    func pick(_ id: String) {
        change(to: id)
        play()
    }

    /// The voice in use, for a menu or a list. A new one says something at once.
    var picked: String {
        get { voice }
        set { if newValue != voice { pick(newValue) } }
    }

    /// A key for another company than the chosen one switches to that one.
    func tryKey() {
        let (chosen, new) = (shown, key.trimmingCharacters(in: .whitespacesAndNewlines))
        let now = Tongue.whose(new) ?? chosen
        guard !trying, !new.isEmpty else { return }
        (trying, problem) = (true, nil)
        Task {
            let wrong = await now.test(new)
            trying = false
            guard chosen == shown else { return }
            problem = wrong ?? (Keychain.own.save(new, as: now.own) ? nil : "The keychain of this Mac did not take the key.")
            if problem == nil {
                speak(with: now)
            }
        }
    }

    /// The key of the one that the person sees.
    func removeKey() {
        Keychain.own.remove(shown.own)
        if looking == nil { use() } else { look() }
    }

    /// Whether its key was given for the voice alone. The other ones think with it too.
    var hasOwnKey: Bool { find(shown) == shown.own }

    private func use() {
        look()
        wake()
    }

    // A test has no mouth, no keys and no company.
    /// Gets the voice in use for the mouth.
    @ObservationIgnored var wake = { Mouth.here?.prepare() ?? () }
    /// Waits for that.
    func ready() async { await Mouth.here?.ready() }
    /// Finds the entry of a key.
    @ObservationIgnored var find: (Tongue) -> String? = { $0.entry }
    /// Asks for the voices that the person made.
    @ObservationIgnored var saved: (Tongue) async -> [(id: String, name: String)] = { await $0.saved() }

    @ObservationIgnored private var plays = 0

    /// Says something with the voice in use, or with another one to try it. The mouth does it, so that
    /// the ear knows that it is Fastdive's own voice.
    func play(_ id: String? = nil) {
        guard let mouth = Mouth.here else { return }
        if mouth.busy {
            mouth.hush()
            mouth.onQuiet?()
        }
        plays += 1
        let turn = plays
        mouth.prepare(id)
        Task {
            await mouth.ready()
            mouth.open()
            mouth.say("Okay, that’s done.")
            mouth.say("Your notes are in the folder, and I moved the meeting to three.")
            if Locale.current.region == .india { mouth.say("और Hindi में भी यही आवाज़ है।") }
            guard let id, id != voice else { return }
            while mouth.busy, turn == plays { try? await Task.sleep(for: .milliseconds(50)) }
            // Its answers keep the voice in use.
            if turn == plays { mouth.prepare() }
        }
    }
}

/// The line of the setup window about Fastdive's voice. The choice opens beside it, because the
/// window has to fit on a small screen.
struct SpeaksView: View {
    @Bindable var speaks = Speaks.own

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                title
                detail(speaks.state)
            }
            Spacer(minLength: 8)
            Button("Choose") { speaks.open = true }
                .popover(isPresented: $speaks.open, arrowEdge: .trailing) { VoicesView(speaks: speaks) }
        }
        .padding(14)
        .onAppear { speaks.look() }
    }
}

/// Everything there is to choose about the voice, beside the setup window.
struct VoicesView: View {
    @Bindable var speaks: Speaks

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            title
            // Without its key it couldn't say a word, so the one in use stays until the key is there.
            Picker("Speaks with", selection: Binding { speaks.shown } set: { if speaks.ready.contains($0) { speaks.speak(with: $0) } else { speaks.look(at: $0) } }) {
                ForEach(Tongue.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            detail(speaks.shown.goes)
            if speaks.asksKey { KeyField(speaks: speaks) } else if speaks.lacksPack { arrival } else { choice }
            if speaks.trouble != nil, !speaks.lacksKey, !speaks.lacksPack { detail(speaks.state) }
        }
        .padding(16)
        .frame(width: 440, alignment: .leading)
        .onAppear { speaks.look() }
        .onDisappear { speaks.look(at: nil) }
    }

    @ViewBuilder private var choice: some View {
        SidePicker(speaks: speaks)
        HStack(spacing: 8) {
            Picker("Voice", selection: $speaks.picked) {
                ForEach(speaks.voices(speaks.side), id: \.id) { voice in
                    let (name, more) = speaks.tongue.parts(of: voice.name)
                    Text(more.isEmpty ? name : "\(name), \(more.lowercased())").tag(voice.id)
                }
                if speaks.side != nil {
                    let others = speaks.voices(nil)
                    if !others.isEmpty { Divider() }
                    ForEach(others, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            .labelsHidden()
            .fixedSize()
            Button("Play") { speaks.play() }
            Spacer(minLength: 0)
            if speaks.entry == speaks.tongue.own { Button("Remove Key") { speaks.removeKey() } }
            if speaks.tongue == .natural { Button("Remove") { speaks.pack.remove() } }
        }
    }

    /// How far the natural voice is on its way here.
    @ViewBuilder private var arrival: some View {
        detail(speaks.state)
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            PackControl(speaks: speaks)
        }
    }
}

// MARK: Parts that the control panel has too

/// Female or male, with one click. The other voice says something at once.
struct SidePicker: View {
    let speaks: Speaks

    var body: some View {
        if speaks.hasSides {
            Picker("Kind of voice", selection: Binding { speaks.side } set: { side in
                if let side, side != speaks.side, speaks.take(side) { speaks.play() }
            }) {
                ForEach(Gender.allCases, id: \.self) { Text($0.name).tag(Gender?.some($0)) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
        } else {
            detail("\(speaks.tongue.name) doesn’t say which of its voices are female or male. Listen, and pick one.")
        }
    }
}

/// A field for a key.
struct KeyField: View {
    @Bindable var speaks: Speaks

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            detail(speaks.problem ?? (speaks.looking == nil ? speaks.trouble?.words(speaks.tongue.name) : nil) ?? "Paste your key. It stays in your keychain.")
            HStack(spacing: 8) {
                SecureField("Key", text: $speaks.key).onSubmit { speaks.tryKey() }.slot()
                if speaks.trying { ProgressView().controlSize(.small) } else { Button("Connect") { speaks.tryKey() }.disabled(speaks.key.isEmpty) }
                if let page = speaks.shown.page { Link("Get a Key", destination: page) }
            }
        }
    }
}

/// Gets the natural voice, stops that, or removes it.
struct PackControl: View {
    let speaks: Speaks

    var body: some View {
        HStack(spacing: 8) {
            if case .coming(let percent) = speaks.pack.state { ProgressView(value: Double(percent), total: 100).frame(width: 110) }
            switch speaks.pack.state {
            case .away: Button("Get It") { speaks.pack.get() }
            case .here: Button("Remove") { speaks.pack.remove() }
            default: Button("Stop") { speaks.pack.remove() }
            }
        }
    }
}

private let title = Text("Speaks with").font(.system(size: 14, weight: .semibold, design: .rounded))

private func detail(_ text: String) -> some View { PanelNote(text) }
