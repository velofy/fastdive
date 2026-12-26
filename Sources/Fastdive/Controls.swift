import AppKit
import Carbon.HIToolbox
import FastdiveKit
import SwiftUI

/// The control panel: one window with everything there is to set.
@MainActor
final class Controls: NSObject, NSWindowDelegate {
    enum Pane: String, CaseIterable, Identifiable {
        case brain, voice, listening, ways, safety, features, phone, permissions, about
        var id: String { rawValue }

        var name: String {
            switch self {
            case .brain: "Thinks With"
            case .voice: "Voice"
            case .listening: "Listening"
            case .ways: "Your Instructions"
            case .safety: "Safety"
            case .features: "Features"
            case .phone: "Phone Line"
            case .permissions: "Permissions"
            case .about: "General"
            }
        }

        var symbol: String {
            switch self {
            case .brain: "brain"
            case .voice: "waveform"
            case .listening: "ear"
            case .ways: "text.quote"
            case .safety: "hand.raised"
            case .features: "square.grid.2x2"
            case .phone: "phone"
            case .permissions: "checkmark.shield"
            case .about: "gearshape"
            }
        }

        /// What it is about, if its rows don't say that.
        var line: String {
            switch self {
            case .listening: "Your words become text on this Mac. The sound goes nowhere else, and isn’t kept."
            case .ways: "How you want things done, in your own words. Such as “My browser is Arc” or “Prices in rupees”."
            case .safety: "What it does by itself, and what it sees."
            case .features: "What else it can do. Most of it works by voice too."
            case .phone: "Text or FaceTime Fastdive from your phone. It does the work on this Mac."
            case .permissions: "What macOS lets Fastdive do."
            case .brain, .voice, .about: ""
            }
        }
    }

    /// The section that the window shows. It is there again the next time.
    @MainActor
    @Observable
    final class Place {
        var pane: Pane { didSet { store.set(pane.rawValue, forKey: "panel") } }
        @ObservationIgnored private let store: UserDefaults

        init(_ store: UserDefaults = .standard) {
            self.store = store
            pane = store.string(forKey: "panel").flatMap(Pane.init) ?? .brain
        }

        /// The next one, or the one before.
        func move(_ by: Int) {
            let all = Pane.allCases, to = all.firstIndex(of: pane)! + by
            if all.indices.contains(to) { pane = all[to] }
        }
    }

    let place: Place
    let login: Login
    private let dive: Dive
    private let setup: Setup
    private let phone: Phone
    private let features: [Feature]
    private let openPhone: () -> Void
    private let prepare: () -> Void
    private var window: NSWindow?

    /// `prepare` runs before the window opens, for the menu that lets one paste.
    init(_ dive: Dive, _ setup: Setup, _ phone: Phone, features: [Feature] = [], openPhone: @escaping () -> Void = {}, place: Place? = nil, login: Login? = nil, prepare: @escaping () -> Void) {
        (self.place, self.login) = (place ?? Place(), login ?? Login())
        (self.dive, self.setup, self.phone, self.features, self.openPhone, self.prepare) = (dive, setup, phone, features, openPhone, prepare)
    }

    func show(_ pane: Pane? = nil) {
        if let pane { place.pane = pane }
        prepare()
        let window = window ?? make()
        self.window = window
        setup.open(for: "panel")
        login.look()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The window, which is not on the screen yet.
    func make() -> NSWindow {
        let w = ControlsWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.place = place
        w.title = "Control Panel"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentMinSize = NSSize(width: 680, height: 440)
        w.contentViewController = NSHostingController(rootView: ControlsView(place: place, dive: dive, setup: setup, phone: phone, features: features, login: login, openPhone: openPhone))
        w.setContentSize(ControlsView.size)
        w.center()
        // Where the person left it, once they have moved it.
        w.setFrameAutosaveName("Fastdive Control Panel")
        return w
    }

    func windowWillClose(_ note: Notification) { setup.close(for: "panel") }

    /// The person may come back from System Settings.
    func windowDidBecomeKey(_ note: Notification) { login.look() }
}

/// The app has no menu bar with keys for its windows, so this one knows its own.
final class ControlsWindow: NSWindow {
    var place: Controls.Place?

    /// The keys with the numbers, wherever a keyboard puts its signs.
    private static let numbers = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return super.performKeyEquivalent(with: event) }
        if event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if let i = Self.numbers.firstIndex(of: Int(event.keyCode)), Controls.Pane.allCases.indices.contains(i) {
            place?.pane = Controls.Pane.allCases[i]
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Escape, when nothing in the window wants it.
    override func cancelOperation(_ sender: Any?) { performClose(nil) }

    /// Tab can go to a control below the edge, and SwiftUI does not follow it there.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard super.makeFirstResponder(responder) else { return false }
        if Keys.own.move, let view = responder as? NSView { view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -30)) }
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown where [kVK_Tab, kVK_UpArrow, kVK_DownArrow].contains(Int(event.keyCode)): Keys.own.move = true
        case .leftMouseDown: Keys.own.move = false
        default: break
        }
        super.sendEvent(event)
    }
}

struct ControlsView: View {
    @Bindable var place: Controls.Place
    let dive: Dive
    let setup: Setup
    let phone: Phone
    var features: [Feature] = []
    var login = Login()
    var openPhone: () -> Void = {}

    /// It fits on a laptop with 13 inches, with the Dock.
    static let size = NSSize(width: 780, height: 580)

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(place: place, dive: dive)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PanelHead(place.pane.name, place.pane.line)
                    switch place.pane {
                    case .brain: BrainPane(dive: dive, setup: setup)
                    case .voice: VoicePane(dive: dive)
                    case .listening: ListeningPane(dive: dive)
                    case .ways: if let ways = features.lazy.compactMap({ $0 as? Ways }).first { WaysPane(ways: ways, draft: ways.draft) }
                    case .safety: SafetyPane(dive: dive, features: features)
                    case .features: FeaturesPane(features: features)
                    case .phone: PhonePane(phone: phone, open: openPhone)
                    case .permissions: PermissionsPane(dive: dive, setup: setup)
                    case .about: AboutPane(dive: dive, login: login) { Reset.all(dive, setup, features, login) }
                    }
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(EdgeInsets(top: 44, leading: 32, bottom: 40, trailing: 32))
                .frame(maxWidth: .infinity)
            }
            // Each section begins at its top.
            .id(place.pane)
            .background(.background)
        }
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 440, maxHeight: .infinity)
        .tint(.fastdive)
    }
}

/// The sections, under Fastdive itself, who says how things are.
private struct Sidebar: View {
    let place: Controls.Place
    let dive: Dive
    @FocusState private var here: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Mascot(dive: dive, height: 30, look: look).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Fastdive").font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text(dive.status).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(minHeight: 44)
            .padding(.bottom, 14)
            VStack(spacing: 2) { ForEach(Array(Controls.Pane.allCases.enumerated()), id: \.element) { row($1, $0 + 1) } }
                .focusable()
                .focused($here)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) {
                    place.move($0.key == .upArrow ? -1 : 1)
                    return .handled
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sections")
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 50, leading: 10, bottom: 12, trailing: 10))
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(Frost())
    }

    private func row(_ pane: Controls.Pane, _ number: Int) -> some View {
        let on = place.pane == pane
        return HStack(spacing: 9) {
            Image(systemName: pane.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? AnyShapeStyle(Color.fastdive) : AnyShapeStyle(.secondary))
                .frame(width: 20)
            Text(pane.name).font(.system(size: 13, weight: on ? .semibold : .regular, design: .rounded))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(.primary.opacity(on ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { if on, here, Keys.own.move { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.fastdive.opacity(0.65), lineWidth: 2.5) } }
        .contentShape(.rect)
        .onTapGesture { place.pane = pane }
        .help("Command-\(number)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pane.name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { place.pane = pane }
    }

    /// Toward the pointer.
    private func look() -> CGPoint {
        guard let window = NSApp?.keyWindow?.frame else { return .zero }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: (mouse.x - window.minX - 36) / 400, y: (window.maxY - 72 - mouse.y) / 400)
    }
}

/// What macOS puts behind a sidebar.
private struct Frost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
