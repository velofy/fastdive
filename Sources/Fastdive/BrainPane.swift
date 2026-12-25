import FastdiveKit
import SwiftUI

/// What it thinks with: the company, the key and the model. To look at a company changes nothing.
/// Only "Think with" does, because it changes where the words and the pictures go.
struct BrainPane: View {
    let dive: Dive
    @Bindable var setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            now
            group("With your own plan", Brain.allCases.filter(\.isProgram))
            group("With a key", Brain.allCases.filter { !$0.isProgram && $0 != .other })
            PanelGroup("With your own address") {
                // One click is enough for what runs here already.
                ForEach(setup.looking == .other ? [] : setup.near) { it in
                    PanelRow(it.name, "It runs on this Mac.") { Button("Set Up") { setup.take(it) }.accessibilityLabel("Set up \(it.name)") }
                }
                BrainRow(setup: setup, brain: .other)
            }
        }
        .buttonStyle(PanelButtons())
        .task { await setup.watch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in setup.lookAgain() }
        .onDisappear { setup.look(at: nil) }
    }

    /// The one in use, or what it lacks.
    private var now: some View {
        let brain = setup.brain, state = setup.state(of: brain)
        return PanelGroup(note: brain == .other && setup.looking == .other ? setup.addressGoes : brain.goes) {
            HStack(spacing: 12) {
                BrainMark(state: state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(setup.name(of: brain)).font(.system(size: 17, weight: .semibold, design: .rounded))
                    PanelNote(state == .used ? "Fastdive thinks with it." : state.words)
                }
                Spacer(minLength: 8)
            }
            .padding(14)
            .accessibilityElement(children: .combine)
            if brain == .other, setup.looking == .other {
                AddressForm(setup: setup).padding(14)
            } else if state == .used || state == .connecting {
                let model = setup.model(of: brain)
                PanelRow("Model", [model.note, brain.sight(of: model).map { "It \($0) see pictures, so Fastdive gives it the names of the controls instead." } ?? ""].filter { !$0.isEmpty }.joined(separator: " ")) { ModelChoice(setup: setup, brain: brain) }
                if brain == .other, let host = Elsewhere.host {
                    PanelRow("Address", host.absoluteString) { Button("Change") { setup.look(at: .other) } }
                } else if setup.given.contains(brain) {
                    PanelRow("Key", "In the keychain of this Mac.") { Button("Remove Key") { setup.removeKey() } }
                }
            } else if setup.looking == nil || setup.looking == brain {
                BrainNeeds(setup: setup, brain: brain).padding(14)
            }
        }
    }

    private func group(_ title: String, _ all: [Brain]) -> some View {
        PanelGroup(title) {
            ForEach(all, id: \.self) { BrainRow(setup: setup, brain: $0) }
        }
    }
}

/// One of those to choose from. A click opens it, to look.
struct BrainRow: View {
    let setup: Setup
    let brain: Brain

    private var chosen: Bool { setup.brain == brain }
    /// The one in use stands over the list, with all that there is to change.
    private var open: Bool { setup.looking == brain && !chosen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if chosen { line } else {
                Button { setup.look(at: open ? nil : brain) } label: { line }
                    .buttonStyle(PlainReach())
                    .accessibilityHint(open ? "Closes it" : "Opens it, and changes nothing yet")
            }
            if open { BrainDetails(setup: setup, brain: brain).padding(EdgeInsets(top: 0, leading: 14, bottom: 14, trailing: 14)) }
        }
    }

    private var line: some View {
        let state = setup.state(of: brain)
        return HStack(spacing: 8) {
            Text(setup.name(of: brain)).font(.system(size: 13, weight: .medium, design: .rounded))
            Spacer(minLength: 8)
            if state == .used { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.green) }
            if chosen, state != .used, state != .connecting { Image(systemName: "exclamationmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange) }
            if state == .ready { Circle().fill(.green).frame(width: 6, height: 6) }
            Text(state.words).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 180 : 0))
                .opacity(chosen ? 0 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(setup.name(of: brain)), \(state.words)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The one button that switches. It has the colour, a little deeper so that white is easy to read on it.
struct MainButton: PrimitiveButtonStyle {
    static let color = Color(red: 0.8, green: 0.27, blue: 0.13)

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.borderedProminent).tint(Self.color).reach([.space, .return]) { _ in configuration.trigger() }
    }
}

/// A row that one can press, also with the keys.
private struct PlainReach: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.plain).reach([.space, .return]) { _ in configuration.trigger() }
    }
}

/// Where the words would go, and the way there.
struct BrainDetails: View {
    let setup: Setup
    let brain: Brain

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelNote(brain == .other ? setup.addressGoes : brain.goes)
            if brain == .other { AddressForm(setup: setup) } else if setup.state(of: brain) == .ready {
                if let news = setup.news { BrainWord(news, good: true) }
                HStack {
                    Button("Think with \(brain.name)") { setup.think(with: brain) }.buttonStyle(MainButton())
                    Spacer(minLength: 8)
                    if !brain.isProgram { Button("Remove Key") { setup.removeKey(of: brain) } }
                }
            } else {
                BrainNeeds(setup: setup, brain: brain)
            }
        }
    }
}

/// What is missing before Fastdive can think with it, and how to get it.
struct BrainNeeds: View {
    let setup: Setup
    let brain: Brain
    var switching = false

    var body: some View {
        switch setup.state(of: brain) {
        case .missing: act(brain.missing, "Install") { setup.install(brain) }
        case .signedOut: act("Sign in with your own account, in Terminal.", "Sign In") { setup.signIn(brain) }
        case .broken(let why): act(why.isEmpty ? "It does not start." : why, "Try Again") { setup.retry() }
        case .lacksAddress: AddressForm(setup: setup)
        case .lacksKey, .badKey: BrainKeyField(setup: setup, brain: brain, switching: switching)
        case .unknown: ProgressView().controlSize(.small)
        case .used, .connecting, .ready: EmptyView()
        }
    }

    private func act(_ text: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            PanelNote(text)
            Spacer(minLength: 8)
            Button(name, action: action)
        }
    }
}

/// A field for a key. Beside it stands what is wrong with it, whose it is, and where one makes one.
struct BrainKeyField: View {
    @Bindable var setup: Setup
    /// Nil when Fastdive finds out by itself.
    let brain: Brain?
    var switching = false
    @FocusState private var typing: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SecureField("Key", text: $setup.key, prompt: Text("Paste your key"))
                    .focused($typing)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .onSubmit { setup.tryKey(switching: switching) }
                    .disabled(setup.trying)
                    .accessibilityLabel(brain.map { "Key for \($0.name)" } ?? "Key")
                if setup.trying {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking the key")
                } else {
                    Button("Connect") { setup.tryKey(switching: switching) }.disabled(setup.key.isEmpty)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                word
                Spacer(minLength: 0)
                if let brain, let page = brain.page {
                    Link("Get a Key", destination: page)
                        .controlSize(.small)
                        .reach([.space, .return]) { _ in openURL(page) }
                        .font(.system(size: 12, design: .rounded))
                        .accessibilityLabel("Get a key from \(brain.name)")
                }
            }
            if let went = setup.went { Button("Think with \(went.name)") { setup.think(with: went) }.buttonStyle(MainButton()) }
        }
        .buttonStyle(PanelButtons())
        .onAppear { typing = true }
        .onChange(of: setup.problem ?? setup.news) { if let word = setup.problem ?? setup.news { AccessibilityNotification.Announcement(word).post() } }
    }

    @ViewBuilder private var word: some View {
        if let problem = setup.problem {
            BrainWord(problem, good: false)
        } else if let news = setup.news {
            BrainWord(news, good: true)
        } else if setup.trying, let owner = setup.owner {
            PanelNote("Asking \(owner.name), for free…")
        } else if !setup.key.isEmpty, let owner = setup.owner, owner != brain {
            PanelNote("This is a key for \(owner.name).")
        } else if let brain, setup.state(of: brain) == .badKey {
            BrainWord("Your key does not work any more. Paste another one.", good: false)
        } else {
            PanelNote("It stays in the keychain of this Mac.")
        }
    }
}

/// An address that the person gives. It is asked for its models first, and used only then.
struct AddressForm: View {
    @Bindable var setup: Setup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                if !setup.near.isEmpty {
                    field("On this Mac") { HStack(spacing: 8) { ForEach(setup.near) { it in Button(it.name) { setup.take(it) } } } }
                }
                field("Address") {
                    HStack(spacing: 8) {
                        TextField("Address", text: $setup.address.host, prompt: Text(verbatim: "http://localhost:11434")).labelsHidden().onSubmit { setup.tryAddress() }
                        if setup.trying { ProgressView().controlSize(.small).accessibilityLabel("Asking it") } else {
                            Button("Test") { setup.tryAddress() }.disabled(setup.address.host.isEmpty)
                        }
                    }
                }
                field("Key") {
                    SecureField("Key", text: $setup.key, prompt: Text("Only if it needs one")).labelsHidden().onSubmit { setup.tryAddress() }
                }
                if setup.knowsAddress {
                    field("Model") {
                        if let models = setup.address.models, !models.isEmpty {
                            Picker("Model", selection: Binding { setup.address.model } set: { id in models.first { $0.id == id }.map(setup.choose) }) {
                                ForEach(models) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .tint(nil)
                            .reach([.upArrow, .downArrow]) { key in
                                let to = (models.firstIndex { $0.id == setup.address.model } ?? 0) + (key == .upArrow ? -1 : 1)
                                if models.indices.contains(to) { setup.choose(models[to]) }
                            }
                        } else {
                            TextField("Model", text: $setup.address.model, prompt: Text("Its name")).labelsHidden()
                        }
                    }
                    GridRow {
                        Text(verbatim: "")
                        Toggle("It can see pictures", isOn: $setup.address.sees)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12, design: .rounded))
                            .reach([.space]) { _ in setup.address.sees.toggle() }
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            if let problem = setup.problem { BrainWord(problem, good: false) } else if let news = setup.news { BrainWord(news, good: true) }
            if setup.knowsAddress {
                if let url = setup.address.url, let advice = Elsewhere.advice(for: url) { PanelNote(advice) }
                HStack {
                    Button("Think with It") { setup.useAddress() }.buttonStyle(MainButton())
                    if setup.brain == .other, setup.given.contains(.other) { Button("Cancel") { setup.look(at: nil) } }
                    Spacer(minLength: 8)
                    if setup.given.contains(.other) { Button("Forget It") { setup.forgetAddress() } }
                }
            }
        }
    }

    private func field(_ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        GridRow {
            Text(name).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).accessibilityHidden(true)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// How something went, in a sentence.
struct BrainWord: View {
    let text: String
    let good: Bool
    init(_ text: String, good: Bool) { (self.text, self.good) = (text, good) }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: good ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(good ? .green : .orange)
        }
        .labelIconToTitleSpacing(6)
        .font(.system(size: 12, design: .rounded))
    }
}

/// Whether it works, at a glance.
struct BrainMark: View {
    let state: Setup.State

    var body: some View {
        Group {
            switch state {
            case .used: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .connecting, .unknown: ProgressView().controlSize(.small)
            default: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            }
        }
        .font(.system(size: 22))
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// The model in use, and the way to another one.
struct ModelChoice: View {
    let setup: Setup
    let brain: Brain

    var body: some View {
        let now = setup.model(of: brain)
        Button { setup.finder.start(setup.known(brain), now: now.id, more: brain != .code) } label: {
            HStack(spacing: 7) {
                Text(now.name.isEmpty ? "Choose" : now.name)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("Model")
        .accessibilityValue(now.name)
        .popover(isPresented: Bindable(setup.finder).open, arrowEdge: .trailing) {
            ModelList(setup: setup, finder: setup.finder, brain: brain).frame(width: 350)
        }
    }
}

extension Brain {
    /// An old Codex counts as missing too, see `Codex.check`, and the same command brings a new one.
    var missing: String { "Not on this Mac yet\(self == .codex ? ", or too old" : ""). This installs it, in Terminal." }

    static let cant = "can’t"

    /// How sure it is that a model doesn't see pictures, as the word before “see”. Nil for one that does.
    /// Some companies don't tell, see `Chat.models`, and neither do most addresses. A model of theirs
    /// gets no pictures, but nobody knows that it can't see them.
    func sight(of model: Model) -> String? {
        guard !model.sees else { return nil }
        let tells = ![.groq, .cerebras, .together, .fireworks, .other].contains(self)
        return tells || models.contains { $0.id == model.id } ? Self.cant : "may not"
    }
}

/// The models to choose from: those that work well first, then all that the company offers. It
/// also holds what somebody types to find one, and which one Return takes.
@Observable
final class Finder {
    var open = false
    var text = "" { didSet { if text != oldValue { at = found.first?.id } } }
    private(set) var all: [Model] = []
    /// The long list is wanted, and whether it is here.
    private(set) var long = false
    private(set) var here = false
    private(set) var at: String?
    /// The line under the short list. Claude Code does not tell its models, so there it is missing.
    static let more = "more models"
    private(set) var hasMore = true

    var found: [Model] {
        let words = text.lowercased().split(separator: " ")
        return all.filter { model in words.allSatisfy { "\(model.name) \(model.id)".lowercased().contains($0) } }
    }

    /// Opens with the short list.
    func start(_ models: [Model], now: String, more: Bool = true) {
        (open, text, long, here, all, at, hasMore) = (true, "", false, false, models, now, more)
    }

    func widen() { (long, text, at) = (true, "", nil) }

    func fill(_ models: [Model], now: String) {
        (all, here) = (models, true)
        at = found.contains { $0.id == now } ? now : found.first?.id
    }

    func move(_ by: Int) {
        let ids = found.map(\.id) + (long || !hasMore ? [] : [Self.more])
        let i = (ids.firstIndex { $0 == at } ?? -1) + by
        if ids.indices.contains(i) { at = ids[i] }
    }
}

/// The arrow keys move through the models, also while one types.
struct ModelList: View {
    let setup: Setup
    @Bindable var finder: Finder
    let brain: Brain
    @FocusState private var typing: Bool
    @FocusState private var here: Bool

    var body: some View {
        if finder.long { long } else { short }
    }

    private var short: some View {
        VStack(spacing: 0) {
            ForEach(finder.all) { model in Button { pick(model) } label: { row(model) }.buttonStyle(.plain) }
            if finder.hasMore {
                Divider().padding(.vertical, 5).padding(.horizontal, 8)
                Button { finder.widen() } label: {
                    line(at: finder.at == Finder.more) { Text("More Models…").font(.system(size: 13, weight: .medium, design: .rounded)) }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .focusable()
        .focused($here)
        .focusEffectDisabled()
        .onKeyPress(keys: [.downArrow, .upArrow], phases: [.down, .repeat]) { move($0.key) }
        .onKeyPress(keys: [.return, .space]) { _ in
            take()
            return .handled
        }
        .onAppear { here = true }
    }

    private var long: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Find a model", text: $finder.text)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .onKeyPress(keys: [.downArrow, .upArrow], phases: [.down, .repeat]) { move($0.key) }
                    .onSubmit { take() }
            }
            .font(.system(size: 13, design: .rounded))
            .padding(12)
            Divider()
            if !finder.here {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity).accessibilityLabel("Asking \(brain.name) for its models")
            } else if finder.found.isEmpty {
                PanelNote("No model has “\(finder.text)” in its name.").padding(20).frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .frame(height: 380)
        .task {
            let all = await setup.offers(of: brain)
            // Closed by now, the finder may show another list.
            if !Task.isCancelled { finder.fill(all, now: setup.model(of: brain).id) }
        }
        .onAppear { typing = true }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(finder.found) { model in Button { pick(model) } label: { row(model) }.buttonStyle(.plain).id(model.id) }
                    if finder.text.isEmpty, finder.all.count == setup.known(brain).count {
                        PanelNote("\(setup.name(of: brain)) tells of no other models right now.").frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 10, leading: 27, bottom: 8, trailing: 8))
                    }
                }
                .padding(6)
            }
            .onChange(of: finder.at, initial: true) { if let at = finder.at { scroll.scrollTo(at) } }
        }
    }

    private func row(_ model: Model) -> some View {
        let now = model.id == setup.model(of: brain).id, sight = brain.sight(of: model)
        // Nobody can choose between two of the same name without what the company calls them.
        let more = !model.note.isEmpty ? model.note : model.id == brain.models.first?.id ? "The usual one." : model.name != model.id && finder.long ? model.id : ""
        return line(now: now, at: finder.at == model.id) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(model.name).font(.system(size: 13, weight: .medium, design: .rounded)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let sight { Text(sight == Brain.cant ? "No pictures" : "May not see pictures").font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).fixedSize() }
                }
                if !more.isEmpty { PanelNote(more) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([model.name, more] + (sight.map { ["It \($0) see pictures."] } ?? [])).filter { !$0.isEmpty }.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " "))
        .accessibilityAddTraits(now ? .isSelected : [])
    }

    private func line(now: Bool = false, at: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.green).opacity(now ? 1 : 0)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.primary.opacity(at ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
    }

    private func move(_ key: KeyEquivalent) -> KeyPress.Result {
        finder.move(key == .downArrow ? 1 : -1)
        return .handled
    }

    private func take() {
        if finder.at == Finder.more { finder.widen() } else if let model = finder.found.first(where: { $0.id == finder.at }) { pick(model) }
    }

    private func pick(_ model: Model) {
        setup.pick(model, for: brain)
        finder.open = false
    }
}
