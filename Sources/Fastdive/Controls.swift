import AppKit
import FastdiveKit
import SwiftUI

/// The control panel: one window with everything there is to set.
@MainActor
final class Controls {
    enum Pane: String, CaseIterable, Identifiable {
        case brain, voice, listening, safety, permissions, about
        var id: String { rawValue }

        var name: String {
            switch self {
            case .brain: "Thinks With"
            case .voice: "Voice"
            case .listening: "Listening"
            case .safety: "Safety"
            case .permissions: "Permissions"
            case .about: "About"
            }
        }

        var symbol: String {
            switch self {
            case .brain: "brain"
            case .voice: "waveform"
            case .listening: "ear"
            case .safety: "hand.raised"
            case .permissions: "checkmark.shield"
            case .about: "info.circle"
            }
        }
    }

    @Observable final class Place { var pane = Pane.brain }

    let place = Place()
    private let dive: Dive
    private let setup: Setup
    private let phone: Phone
    private let prepare: () -> Void
    private var window: NSWindow?

    /// `prepare` runs before the window opens, for the menu that lets one paste.
    init(_ dive: Dive, _ setup: Setup, _ phone: Phone, prepare: @escaping () -> Void) {
        (self.dive, self.setup, self.phone, self.prepare) = (dive, setup, phone, prepare)
    }

    func show(_ pane: Pane? = nil) {
        if let pane { place.pane = pane }
        prepare()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ControlsView(place: place, dive: dive, setup: setup, phone: phone)))
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.title = "Fastdive"
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 760, height: 540))
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct ControlsView: View {
    @Bindable var place: Controls.Place
    let dive: Dive
    let setup: Setup
    let phone: Phone

    var body: some View {
        NavigationSplitView {
            List(Controls.Pane.allCases, selection: Binding { place.pane } set: { place.pane = $0 ?? place.pane }) { pane in
                Label(pane.name, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(180)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch place.pane {
                    case .brain: BrainPane(dive: dive, setup: setup)
                    case .voice: VoicePane(dive: dive)
                    case .listening: ListeningPane(dive: dive)
                    case .safety: SafetyPane(dive: dive)
                    case .permissions: PermissionsPane(dive: dive, setup: setup)
                    case .about: AboutPane()
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(place.pane.name)
        }
    }
}
