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
            group("With your own address", [.other])
        }
        .task { await setup.watch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in setup.lookAgain() }
        .onDisappear { setup.look(at: nil) }
    }

    /// The one in use, or what it lacks.
    private var now: some View {
        let brain = setup.brain, state = setup.state(of: brain)
        return PanelGroup(note: brain.goes) {
            HStack(spacing: 12) {
                BrainMark(state: state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(brain.name).font(.system(size: 17, weight: .semibold, design: .rounded))
                    PanelNote(state == .used ? "Fastdive thinks with it." : state.words)
                }
                Spacer(minLength: 8)
            }
            .padding(14)
            .accessibilityElement(children: .combine)
            if state == .used || state == .connecting {
                let model = setup.model(of: brain)
                PanelRow("Model", model.sees ? "" : BrainPane.blind) { ModelChoice(setup: setup, brain: brain) }
                if setup.given.contains(brain), brain != .other {
                    PanelRow("Key", "In the keychain of this Mac.") { Button("Remove Key") { setup.removeKey() } }
                }
            } else if setup.looking == nil || setup.looking == brain {
                BrainNeeds(setup: setup, brain: brain).padding(14)
            }
        }
    }

    static let blind = "It can’t see pictures, so Fastdive tells it the names of the controls."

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
    private var open: Bool { setup.looking == brain && !chosen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if chosen { line } else {
                Button { setup.look(at: open ? nil : brain) } label: { line }
                    .buttonStyle(.plain)
                    .accessibilityHint(open ? "Closes it" : "Opens it, and changes nothing yet")
            }
            if open { BrainDetails(setup: setup, brain: brain).padding(EdgeInsets(top: 0, leading: 14, bottom: 14, trailing: 14)) }
        }
    }

    private var line: some View {
        let state = setup.state(of: brain)
        return HStack(spacing: 8) {
            Text(brain.name).font(.system(size: 13, weight: .medium, design: .rounded))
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
        .accessibilityLabel("\(brain.name), \(state.words)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Where the words would go, and the way there.
struct BrainDetails: View {
    let setup: Setup
    let brain: Brain

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PanelNote(brain.goes)
            if brain == .other { AddressForm(setup: setup) } else if setup.state(of: brain) == .ready {
                if let news = setup.news { BrainWord(news, good: true) }
                HStack {
                    Button("Think with \(brain.name)") { setup.think(with: brain) }.buttonStyle(.borderedProminent)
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
        case .missing: act("Not on this Mac yet. This installs it, in Terminal.", "Install") { setup.install(brain) }
        case .signedOut: act("Sign in with your own account, in Terminal.", "Sign In") { setup.signIn(brain) }
        case .broken(let why): act(why.isEmpty ? "It does not start." : why, "Try Again") { setup.retry() }
        case .lacksAddress: AddressForm(setup: setup)
        case .lacksKey, .badKey: KeyField(setup: setup, brain: brain, switching: switching)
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
struct KeyField: View {
    @Bindable var setup: Setup
    /// Nil when Fastdive finds out by itself.
    let brain: Brain?
    var switching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SecureField("Key", text: $setup.key, prompt: Text("Paste your key"))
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
                        .font(.system(size: 12, design: .rounded))
                        .accessibilityLabel("Get a key from \(brain.name)")
                }
            }
        }
        .onChange(of: setup.problem) { if let problem = setup.problem { AccessibilityNotification.Announcement(problem).post() } }
    }

    @ViewBuilder private var word: some View {
        if let problem = setup.problem {
            BrainWord(problem, good: false)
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
                        } else {
                            TextField("Model", text: $setup.address.model, prompt: Text("Its name")).labelsHidden()
                        }
                    }
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        Toggle("It can see pictures", isOn: $setup.address.sees).font(.system(size: 12, design: .rounded))
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            if let problem = setup.problem { BrainWord(problem, good: false) } else if let news = setup.news { BrainWord(news, good: true) }
            if setup.knowsAddress {
                HStack {
                    Button("Think with It") { setup.useAddress() }.buttonStyle(.borderedProminent)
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

/// The short list of models first, then all of them.
struct ModelChoice: View {
    let setup: Setup
    let brain: Brain

    var body: some View {
        let now = setup.model(of: brain)
        Menu(now.name.isEmpty ? "Choose" : now.name) {
            Picker("Model", selection: Binding { now.id } set: { id in
                if let model = known.first(where: { $0.id == id }) { setup.pick(model, for: brain) }
            }) {
                ForEach(known) { Text(name($0)).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("More Models…") { setup.finder.start() }
        }
        .accessibilityLabel("Model")
        .accessibilityValue(now.name)
        .popover(isPresented: Bindable(setup.finder).open, arrowEdge: .trailing) {
            ModelList(setup: setup, finder: setup.finder, brain: brain)
        }
    }

    /// Those that work well, and the one in use if it is another.
    private var known: [Model] {
        let now = setup.model(of: brain)
        return brain.models + (brain.models.contains { $0.id == now.id } || now.id.isEmpty ? [] : [now])
    }

    private func name(_ model: Model) -> String {
        model.name + (model.id == brain.models.first?.id ? ", the usual one" : "") + (model.sees ? "" : ", no pictures")
    }
}

/// What somebody types to find a model, and the one that Return takes.
@Observable
final class Finder {
    var open = false
    var text = "" { didSet { if text != oldValue { at = found.first?.id } } }
    /// All that the company offers. Nil until it has answered.
    var all: [Model]?
    private(set) var at: String?

    var found: [Model] {
        let words = text.lowercased().split(separator: " ")
        return (all ?? []).filter { model in words.allSatisfy { "\(model.name) \(model.id)".lowercased().contains($0) } }
    }

    func start() { (open, text, all, at) = (true, "", nil, nil) }

    func fill(_ models: [Model], now: String) {
        all = models
        at = found.contains { $0.id == now } ? now : found.first?.id
    }

    func move(_ by: Int) {
        let i = (found.firstIndex { $0.id == at } ?? -1) + by
        if found.indices.contains(i) { at = found[i].id }
    }
}

/// All models that a company offers, with a field to find one. The arrow keys move through them
/// while one types.
struct ModelList: View {
    let setup: Setup
    @Bindable var finder: Finder
    let brain: Brain
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Find a model", text: $finder.text)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .onKeyPress(keys: [.downArrow, .upArrow], phases: [.down, .repeat]) {
                        finder.move($0.key == .downArrow ? 1 : -1)
                        return .handled
                    }
                    .onSubmit { if let model = finder.found.first(where: { $0.id == finder.at }) { pick(model) } }
            }
            .font(.system(size: 13, design: .rounded))
            .padding(12)
            Divider()
            if finder.all == nil {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity).accessibilityLabel("Asking \(brain.name) for its models")
            } else if finder.found.isEmpty {
                PanelNote(finder.text.isEmpty ? "\(brain.name) does not tell its models." : "No model has “\(finder.text)” in its name.").padding(20).frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .frame(width: 340, height: 360)
        .task { finder.fill(await setup.offers(of: brain), now: setup.model(of: brain).id) }
        .onAppear { typing = true }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(finder.found) { model in
                        Button { pick(model) } label: { row(model) }.buttonStyle(.plain).id(model.id)
                    }
                }
                .padding(6)
            }
            .onChange(of: finder.at, initial: true) { if let at = finder.at { scroll.scrollTo(at) } }
        }
    }

    private func row(_ model: Model) -> some View {
        let now = model.id == setup.model(of: brain).id
        return HStack(spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.green).opacity(now ? 1 : 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name).font(.system(size: 13, design: .rounded))
                if model.name != model.id { Text(model.id).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if !model.sees { Text("No pictures").font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(finder.at == model.id ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.name + (model.sees ? "" : ", can’t see pictures"))
        .accessibilityAddTraits(now ? .isSelected : [])
    }

    private func pick(_ model: Model) {
        setup.pick(model, for: brain)
        finder.open = false
    }
}
