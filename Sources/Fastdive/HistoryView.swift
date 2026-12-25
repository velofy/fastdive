import CFastdive
import FastdiveKit
import Observation
import SwiftUI

/// What the person looks at in the window.
@MainActor
@Observable
final class Browsing {
    var text = ""
    var picked: UUID?
    var opened: Set<UUID> = []
    var clears = false
    /// The request under the pointer, and the one that was just copied.
    var over: UUID?
    var copied: UUID?

    /// Somebody who comes here mostly wants to know about the last one.
    func open(_ last: Deed?) {
        picked = last?.id
        opened = Set([last?.id].compactMap { $0 })
        text = ""
    }

    func toggle(_ id: UUID) { opened.formSymmetricDifference([id]) }

    func copy(_ deed: Deed) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(HistoryView.report(deed), forType: .string)
        copied = deed.id
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == deed.id { copied = nil }
        }
    }
}

/// The window with all that Fastdive did, by day. A request opens to its steps: they hang on a thread
/// that ends at Fastdive itself, with its last words.
struct HistoryView: View {
    let history: History
    @Bindable var browsing: Browsing
    @FocusState private var focus: Place?
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Place { case search, list }

    private struct Day: Identifiable {
        let id: Date
        var deeds: [Deed]
    }

    /// The newest first.
    private var days: [Day] {
        let looked = browsing.text.trimmingCharacters(in: .whitespaces)
        var out: [Day] = []
        for deed in history.ledger.deeds.reversed() where looked.isEmpty || deed.has(looked) {
            let day = Calendar.current.startOfDay(for: deed.at)
            if out.last?.id == day { out[out.count - 1].deeds.append(deed) } else { out.append(Day(id: day, deeds: [deed])) }
        }
        return out
    }

    var body: some View {
        let days = days
        VStack(spacing: 0) {
            head
            if days.isEmpty { nothing } else { list(days) }
        }
        .frame(minWidth: 440, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
        .ignoresSafeArea(edges: .top)
        .background { keys }
        .onAppear { focus = .list }
        .confirmationDialog("Clear the whole history?", isPresented: $browsing.clears) {
            Button("Clear", role: .destructive) { history.clear() }
        } message: {
            Text("It is only on this Mac, so nobody can bring it back.")
        }
    }

    // MARK: The top

    private var head: some View {
        HStack(spacing: 12) {
            Text("What it did").font(.system(size: 22, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search", text: $browsing.text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .rounded))
                    .focused($focus, equals: .search)
                    .onExitCommand { (browsing.text, focus) = ("", .list) }
                    .onSubmit { focus = .list }
            }
            .padding(.horizontal, 10)
            .frame(width: 170, height: 28)
            .background(.primary.opacity(0.06), in: .capsule)
            .overlay(Capsule().stroke(.primary.opacity(focus == .search ? 0.35 : 0), lineWidth: 1.5))
            Menu {
                Toggle("Keep a History", isOn: Binding { history.on } set: { history.on = $0 })
                Divider()
                Button("Clear…") { browsing.clears = true }.disabled(history.ledger.deeds.isEmpty)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28).contentShape(.circle)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .background(.primary.opacity(0.06), in: .circle)
            .fixedSize()
            .accessibilityLabel("History settings")
        }
        .padding(.leading, 28)
        .padding(.trailing, 20)
        // The buttons of the window are above it.
        .padding(.top, 44)
        .padding(.bottom, 16)
    }

    private var nothing: some View {
        VStack(spacing: 10) {
            Still(mood: browsing.text.isEmpty ? .calm : .sorry).frame(width: 74, height: 74)
            Text(!browsing.text.isEmpty ? "Nothing with “\(browsing.text)”" : history.on ? "Nothing yet" : "The history is off").font(.system(size: 15, weight: .semibold, design: .rounded))
            if browsing.text.isEmpty {
                Text(history.on ? "Ask Fastdive for something, and its steps will be here." : "Fastdive forgets each request when it is done.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.secondary)
                if !history.on { Button("Keep a History") { history.on = true }.padding(.top, 6) }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 40)
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: The list

    private func list(_ days: [Day]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(days) { day in
                        Text(Self.name(day.id))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 16)
                            .padding(.top, day.id == days.first?.id ? 4 : 26)
                            .padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.deeds) { deed in
                            DeedView(deed: deed, runs: history.now?.id == deed.id && deed.end == nil, browsing: browsing, isPicked: focus == .list && browsing.picked == deed.id) {
                                (browsing.picked, focus) = (deed.id, .list)
                                toggle(deed.id)
                            }
                            .id(deed.id)
                        }
                    }
                    Text("It stays on this Mac for 30 days. What looks like a password, a card number, a code or a key is masked.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 16)
                        .padding(.top, 28)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 28)
            }
            .focusable()
            .focused($focus, equals: .list)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .space, .return]) { press(press: $0, days, scroll) }
            .onCopyCommand { history.ledger.deeds.first { $0.id == browsing.picked }.map { [NSItemProvider(object: Self.report($0) as NSString)] } ?? [] }
        }
    }

    private func press(press: KeyPress, _ days: [Day], _ scroll: ScrollViewProxy) -> KeyPress.Result {
        let all = days.flatMap { $0.deeds.map(\.id) }
        let picked = browsing.picked, i = picked.flatMap(all.firstIndex)
        switch press.key {
        case .upArrow, .downArrow:
            let to = i.map { $0 + (press.key == .upArrow ? -1 : 1) } ?? 0
            guard all.indices.contains(to) else { return .handled }
            browsing.picked = all[to]
            scroll.scrollTo(all[to])
        case .leftArrow: if let picked, browsing.opened.contains(picked) { toggle(picked) }
        case .rightArrow: if let picked, !browsing.opened.contains(picked) { toggle(picked) }
        default: if let picked, i != nil { toggle(picked) }
        }
        return .handled
    }

    private func toggle(_ id: UUID) {
        withAnimation(still ? nil : .easeOut(duration: 0.16)) { browsing.toggle(id) }
    }

    /// Fastdive has no menu bar with these.
    private var keys: some View {
        Group {
            Button("Search") { focus = .search }.keyboardShortcut("f")
            Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    private static func name(_ day: Date) -> String {
        let calendar = Calendar.current
        return calendar.isDateInToday(day) ? "Today" : calendar.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// What goes to the clipboard, with what somebody needs to know who looks into it.
    static func report(_ deed: Deed) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?", os = ProcessInfo.processInfo.operatingSystemVersion
        return "Fastdive \(version), macOS \(os.majorVersion).\(os.minorVersion)\n\(deed.report)"
    }
}

/// Colours with a meaning. Each of them stands beside a sign and words that say the same.
private enum Tint {
    static let wrong = tint(0.70, 0.23, 0.15, dark: 0.95, 0.52, 0.42)
    static let asked = tint(0.58, 0.39, 0.03, dark: 0.92, 0.73, 0.38)

    private static func tint(_ r: Double, _ g: Double, _ b: Double, dark dr: Double, _ dg: Double, _ db: Double) -> Color {
        Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: dr, green: dg, blue: db, alpha: 1) : NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        })
    }
}

/// The mascot as it looks once nothing moves any more.
struct Still: View {
    let mood: Face.Mood

    private static var poses: [Face.Mood: FdPose] = [:]
    private static func pose(_ mood: Face.Mood) -> FdPose {
        if let known = poses[mood] { return known }
        let face = Face()
        // It blinks now and then, so the pose with the widest eyes counts.
        let all = (1...60).map { face.pose(at: Double($0) / 20, mood: mood, look: .zero) }.suffix(20)
        poses[mood] = all.max { $0.eyes < $1.eyes }!
        return poses[mood]!
    }

    var body: some View {
        Canvas { context, size in
            let pose = Self.pose(mood)
            context.withCGContext { Arrow.draw(pose, in: $0, center: CGPoint(x: size.width / 2, y: size.height / 2), size: size.height * 0.36) }
        }
        .accessibilityHidden(true)
    }
}

/// One request: a line, and its steps when it is open.
private struct DeedView: View {
    let deed: Deed
    let runs: Bool
    let browsing: Browsing
    let isPicked: Bool
    let toggle: () -> Void
    private var isOpen: Bool { browsing.opened.contains(deed.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) { line }.buttonStyle(.plain).focusable(false)
            if isOpen { steps.padding(.leading, 78).padding(.trailing, 16).padding(.top, 4).padding(.bottom, 16) }
        }
        .background(.primary.opacity(isOpen ? 0.045 : browsing.over == deed.id ? 0.03 : 0), in: shape)
        .overlay(shape.stroke(.primary.opacity(isPicked ? 0.18 : 0), lineWidth: 1.5))
        .onHover { if $0 { browsing.over = deed.id } else if browsing.over == deed.id { browsing.over = nil } }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    // MARK: The line

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .trailing, spacing: 5) {
                Text(deed.at.formatted(date: .omitted, time: .shortened)).font(.system(size: 12, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(width: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(deed.title).font(.system(size: 14, weight: .medium, design: .rounded)).lineLimit(isOpen ? 12 : 2)
                if !isOpen || deed.from != .mac {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let (sign, name) = origin { Label(name, systemImage: sign).labelStyle(Tight()) }
                        if !isOpen { Text(gist).lineLimit(1) }
                    }
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let (sign, name, tint) = mark {
                Label(name, systemImage: sign).labelStyle(Tight()).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(tint).fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .accessibilityHint(isOpen ? "Hides its steps" : "Shows its steps")
    }

    /// Where the request came from, if not from the Mac itself.
    private var origin: (String, String)? {
        switch deed.from {
        case .mac, .app: nil
        case .text: ("message", isOpen ? "Asked by text" : "By text.")
        case .call: ("phone", isOpen ? "Asked in a call" : "In a call.")
        case .routine: ("clock", isOpen ? "It was time for it" : "On time.")
        }
    }

    private var gist: String {
        if runs { return "Working on it" }
        if deed.from == .app, case .question(_, _, _, _, let yes, let how)? = deed.acts.first { return Deed.answer(yes, how, call: false).capitalizedFirst }
        if !deed.words.isEmpty, deed.end != .stopped { return deed.words }
        let count = deed.acts.filter(\.isStep).count
        return count == 0 ? deed.end == .left ? "Left for the next request" : "No steps" : count == 1 ? name(of: deed.acts.first(where: \.isStep)) : "\(count) steps"
    }

    private func name(of act: Deed.Act?) -> String { if case .step(let name, _, _, _)? = act { name } else { "" } }

    /// What stands out: something went wrong, or the person said no.
    private var mark: (String, String, Color)? {
        let failed = deed.acts.filter(\.failed).count
        if runs { return nil }
        if deed.end == .failed { return ("xmark", "Did not work", Tint.wrong) }
        if deed.refused { return ("hand.raised", "You said no", Tint.asked) }
        if deed.end == .stopped { return ("stop", "Stopped", .secondary) }
        if failed > 0 { return ("xmark", failed == 1 ? "1 step failed" : "\(failed) steps failed", Tint.wrong) }
        if deed.end == nil { return ("exclamationmark", "Not finished", Tint.wrong) }
        return nil
    }

    // MARK: The steps

    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(deed.acts.enumerated()), id: \.offset) { i, act in
                ActView(act: act, app: app(i), isWaiting: runs && i == deed.acts.count - 1, isCall: deed.from == .call)
                    // The thread goes from the middle of one sign to the next, and down to Fastdive.
                    .background(alignment: .topLeading) {
                        if deed.from != .app || i < deed.acts.count - 1 { Rectangle().fill(.primary.opacity(0.14)).frame(width: 1.5).padding(.top, 18).padding(.leading, 8.25).offset(y: 6) }
                    }
            }
            if deed.from != .app { ending }
            Button { browsing.copy(deed) } label: { Label(browsing.copied == deed.id ? "Copied" : "Copy", systemImage: browsing.copied == deed.id ? "checkmark" : "doc.on.doc").labelStyle(Tight()) }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.top, 12)
                .padding(.leading, 30)
                .help("Copies all of it as text, for a report about a problem")
        }
    }

    /// The app of a step, when the step before it was in another one.
    private func app(_ i: Int) -> String {
        guard case .step(_, _, let app, _) = deed.acts[i] else { return "" }
        for act in deed.acts[..<i].reversed() { if case .step(_, _, let last, _) = act { return app == last ? "" : app } }
        return app
    }

    private var ending: some View {
        HStack(alignment: .center, spacing: 4) {
            Still(mood: runs ? .working : deed.end == .done ? .happy : deed.end == .stopped || deed.end == .left ? .calm : .sorry).frame(width: 38, height: 38)
            Caption(text: last)
                .frame(maxWidth: 330, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.leading, -10)
        .padding(.top, 10)
    }

    private var last: String {
        if runs { return "Working on it…" }
        switch deed.end {
        case .left: return "You said something else, so I went on with that."
        case nil: return "I was closed before this was done."
        case .stopped: return "Stopped."
        case .failed: return deed.words.isEmpty ? "That did not work." : deed.words
        case .done: return deed.words.isEmpty ? "Done." : deed.words
        }
    }
}

/// A step, or a question with its answer.
private struct ActView: View {
    let act: Deed.Act
    /// The app, when it is another one than before.
    let app: String
    let isWaiting: Bool
    let isCall: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            sign.frame(width: 18, height: 18)
            words.padding(.top, 0.5)
            Spacer(minLength: 0)
            if !app.isEmpty { Text(app).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).lineLimit(1).fixedSize().padding(.top, 1.5) }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var sign: some View {
        switch act {
        case .step(_, _, _, let why) where why == nil || why == Deed.halted: Circle().fill(.secondary).frame(width: 6, height: 6)
        case .step: badge("xmark", Tint.wrong)
        case .question(_, _, _, _, let yes, _): badge(yes == true ? "checkmark" : yes == false ? "hand.raised.fill" : "questionmark", yes == true ? .secondary : Tint.asked)
        }
    }

    private func badge(_ name: String, _ tint: some ShapeStyle) -> some View {
        Image(systemName: name).font(.system(size: 9, weight: .bold)).foregroundStyle(.background).frame(width: 18, height: 18).background(tint, in: .circle).accessibilityHidden(true)
    }

    @ViewBuilder private var words: some View {
        switch act {
        case .step(let name, let text, _, let why):
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium, design: .rounded))
                // What did not fit into the name.
                if !text.isEmpty, !name.contains(text) { detail(text) }
                if let why { note(why == Deed.halted ? "Stopped here" : why.isEmpty ? "Did not work" : "Did not work: \(why)", why == Deed.halted ? .secondary : Tint.wrong) }
            }
        case .question(let title, let what, let about, _, let yes, let how):
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium, design: .rounded))
                if !what.isEmpty { detail(what) }
                if !about.isEmpty { detail(about.capitalizedFirst) }
                note(isWaiting && yes == nil ? "Waiting for your answer" : Deed.answer(yes, how, call: isCall).capitalizedFirst, yes == true ? .secondary : Tint.asked)
            }
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).lineLimit(8).textSelection(.enabled)
    }

    private func note(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(tint).lineLimit(4)
    }
}

/// A sign close to its word.
private struct Tight: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
