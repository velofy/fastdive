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
        var pane: Pane {
            didSet {
                guard pane != oldValue else { return }
                store.set(pane.rawValue, forKey: "panel")
                speaks.look(at: nil)
                if !returns { trail.append(oldValue) }
            }
        }
        /// The sections before this one, since the window opened.
        private var trail: [Pane] = []
        @ObservationIgnored private var returns = false
        @ObservationIgnored private let store: UserDefaults
        @ObservationIgnored let speaks: Speaks

        init(_ store: UserDefaults = .standard, speaks: Speaks? = nil) {
            (self.store, self.speaks) = (store, speaks ?? .own)
            pane = store.string(forKey: "panel").flatMap(Pane.init) ?? .brain
        }

        /// A page inside of a section: a company whose voice the person looks at.
        var page: Tongue? { pane == .voice ? speaks.looking : nil }
        /// Where Back leads. Nil if there is nothing before.
        var behind: Pane? { page != nil ? .voice : trail.last }

        /// To the start of a section, also from a page inside of it.
        func go(_ to: Pane) {
            speaks.look(at: nil)
            pane = to
        }

        @discardableResult
        func back() -> Bool {
            if page != nil {
                speaks.look(at: nil)
                return true
            }
            guard let last = trail.popLast() else { return false }
            returns = true
            pane = last
            returns = false
            return true
        }

        /// The window closes. The next time begins anew.
        func leave() {
            trail = []
            speaks.look(at: nil)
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
        if let pane { place.go(pane) }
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
        w.backgroundColor = NSColor(srgbRed: 0.106, green: 0.255, blue: 0.322, alpha: 1)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentMinSize = NSSize(width: 720, height: 460)
        w.contentViewController = NSHostingController(rootView: ControlsView(place: place, dive: dive, setup: setup, phone: phone, features: features, login: login, openPhone: openPhone))
        w.setContentSize(ControlsView.size)
        w.center()
        // Where the person left it, once they have moved it.
        w.setFrameAutosaveName("Fastdive Control Panel")
        return w
    }

    func windowWillClose(_ note: Notification) {
        setup.close(for: "panel")
        place.leave()
    }

    /// The person may come back from System Settings.
    func windowDidBecomeKey(_ note: Notification) { login.look() }
}

/// The app has no menu bar with keys for its windows, so this one knows its own.
class ControlsWindow: NSWindow {
    var place: Controls.Place?

    /// The keys with the numbers, wherever a keyboard puts its signs.
    private static let numbers = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return super.performKeyEquivalent(with: event) }
        if event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if Int(event.keyCode) == kVK_ANSI_LeftBracket || event.charactersIgnoringModifiers == "[" { return place?.back() ?? false }
        if let i = Self.numbers.firstIndex(of: Int(event.keyCode)), Controls.Pane.allCases.indices.contains(i) {
            place?.go(Controls.Pane.allCases[i])
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Escape, when nothing in the window wants it. From a page inside of a section it goes back first.
    override func cancelOperation(_ sender: Any?) { if place?.page != nil { place?.back() } else { performClose(nil) } }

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
        // The button at the side of a mouse, as in a browser.
        case .otherMouseDown where event.buttonNumber == 3: place?.back()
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
    static let size = NSSize(width: 840, height: 600)

    var body: some View {
        HStack(spacing: 0) {
            // Over the shadow of the sheet.
            Sidebar(place: place, dive: dive).zIndex(1)
            sheet.padding(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 10))
        }
        .background(Wall())
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity)
        .tint(.fastdive)
    }

    /// The paper on the wall. All settings are on it.
    private var sheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                PanelHead(place.page?.name ?? place.pane.name, place.page?.goes ?? place.pane.line)
                switch place.pane {
                case .brain: BrainPane(dive: dive, setup: setup)
                case .voice: VoicePane(dive: dive, speaks: place.speaks)
                case .listening: ListeningPane(dive: dive)
                case .ways: if let ways = features.lazy.compactMap({ $0 as? Ways }).first { WaysPane(ways: ways, draft: ways.draft) }
                case .safety: SafetyPane(dive: dive, features: features)
                case .features: FeaturesPane(features: features)
                case .phone: PhonePane(phone: phone, open: openPhone)
                case .permissions: PermissionsPane(dive: dive, setup: setup)
                case .about: AboutPane(dive: dive, login: login) { Reset.all(dive, setup, features, login) }
                }
            }
            .padding(EdgeInsets(top: 66, leading: 0, bottom: 52, trailing: 0))
            .modifier(Column())
        }
        // Each section begins at its top.
        .id([place.pane.rawValue, place.page?.rawValue])
        .overlay(alignment: .topLeading) { if let behind = place.behind { BackBar(to: behind.name) { place.back() } } }
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
    }
}

/// The one left edge that everything on the sheet has.
private struct Column: ViewModifier {
    func body(content: Content) -> some View { content.frame(maxWidth: 580, alignment: .leading).padding(.horizontal, 44).frame(maxWidth: .infinity) }
}

/// The way back, always at the same place. What scrolls fades under it.
private struct BackBar: View {
    let to: String
    let back: () -> Void

    var body: some View {
        Button(action: back) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                Text(to)
            }
        }
        .buttonStyle(PanelButtons())
        .help("Command-[")
        .accessibilityLabel("Back to \(to)")
        .padding(.vertical, 18)
        .modifier(Column())
        .background(LinearGradient(stops: [.init(color: .paper, location: 0.55), .init(color: .paper.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
    }
}

/// The sections, under Fastdive itself, who says how things are.
private struct Sidebar: View {
    let place: Controls.Place
    let dive: Dive
    @FocusState private var here: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Mascot(dive: dive, height: 38, look: look).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fastdive").font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(dive.status).font(.system(size: 11, design: .rounded)).opacity(0.72).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(minHeight: 48)
            .padding(.bottom, 20)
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
        .foregroundStyle(Color.chalk)
        .padding(EdgeInsets(top: 52, leading: 12, bottom: 12, trailing: 12))
        .frame(width: 212)
        .frame(maxHeight: .infinity)
    }

    private func row(_ pane: Controls.Pane, _ number: Int) -> some View {
        let on = place.pane == pane
        return HStack(spacing: 10) {
            Image(systemName: pane.symbol).font(.system(size: 13)).frame(width: 20).opacity(on ? 1 : 0.72)
            Text(pane.name).font(.system(size: 13.5, weight: on ? .semibold : .medium, design: .rounded)).opacity(on ? 1 : 0.86)
            Spacer(minLength: 0)
        }
        .foregroundStyle(on ? Color.ink : .chalk)
        .padding(.horizontal, 10)
        .frame(height: 34)
        // The same paper as the sheet that it opens.
        .background(Color.paper.opacity(on ? 1 : 0), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay { if on, here, Keys.own.move { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.fastdive, lineWidth: 2.5) } }
        .contentShape(.rect)
        .onTapGesture { place.go(pane) }
        .help("Command-\(number)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pane.name)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { place.go(pane) }
    }

    /// Toward the pointer.
    private func look() -> CGPoint {
        guard let window = NSApp?.keyWindow?.frame else { return .zero }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: (mouse.x - window.minX - 36) / 400, y: (window.maxY - 72 - mouse.y) / 400)
    }
}
