import AppKit
import Carbon.HIToolbox
@testable import Fastdive
@testable import FastdiveKit
import Observation
import ServiceManagement
import SwiftUI
import Testing

/// The control panel, in a window that nobody sees, on a Mac that is only played.
@MainActor
@Suite(.serialized)
final class PanelTests {
    private let mac = Trial()
    private let dive: Dive
    private let setup: Setup
    private let phone: Phone
    private let features: [Feature]
    private let store = UserDefaults(suiteName: "fastdive-panel-test")!
    /// Short, because the path of a socket has only room for so much.
    private let home = URL(filePath: "/tmp/fdp\(UInt32.random(in: 0...UInt32.max))")
    private let place: Controls.Place
    private let controls: Controls
    private let login: Login
    private let window: NSWindow
    /// The defaults of the tests, to put back what a test changed.
    private let before: [String: Any]
    private static let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName

    private nonisolated static func mine(_ key: String) -> Bool {
        ["always", "formal", "aloud", "show", "hearsYes", "careful", "narrow", "brain", "microphone", "voice", "agentsDone", "line", "other.host"].contains(key)
            || ["model.", "voice.", "away.", "NSWindow Frame Fastdive"].contains { key.hasPrefix($0) }
    }

    init() throws {
        before = UserDefaults.standard.dictionaryRepresentation().filter { Self.mine($0.key) }
        store.removePersistentDomain(forName: "fastdive-panel-test")
        UserDefaults.standard.set("natural", forKey: "voice")
        UserDefaults.standard.set("code", forKey: "brain")
        dive = Dive(trial: mac)
        (dive.always, dive.formal, dive.aloud, dive.careful, dive.show, dive.hearsYes, dive.narrow) = (true, false, true, false, false, true, false)
        setup = Setup(dive, ways: .quiet)
        phone = Phone(dive, trial: (URL(string: "http://127.0.0.1:9")!, "+14155550132", 0.02))
        for agent in [".claude", ".codex"] { try FileManager.default.createDirectory(at: home.appending(path: agent), withIntermediateDirectories: true) }
        try FileManager.default.createDirectory(at: home.appending(path: "Kept"), withIntermediateDirectories: true)
        let routines = [
            Routine(name: "Calendar", what: "open my calendar and tell me what is first", hour: 9, days: [2, 3, 4, 5, 6], since: Date()),
            Routine(name: "Inbox", what: "tell me about new mail from Paul", hour: 18, days: [1, 2, 3, 4, 5, 6, 7], since: Date(), paused: ""),
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(routines).write(to: home.appending(path: "routines.json"))
        store.set(["com.apple.mail"], forKey: "askApps")
        store.set(["crm.example"], forKey: "askSites")
        let keep = Keep(dive)
        keep.folder = home.appending(path: "Kept")
        let helpers = Helpers(dive, place: .init(home: home, hook: URL(filePath: "/usr/bin/true")))
        features = [Tour(dive), Dictation(dive), Prompts(dive, mac: .init(front: { .init(pid: 9, bundle: "com.apple.Notes", name: "Notes") }), store: store), keep,
                    Routines(dive, file: home.appending(path: "routines.json")), Jobs(dive, root: home), helpers, Away(dive, phone), History(dive, in: home.appending(path: "history.jsonl"), store: store)]
        place = Controls.Place(store)
        let state = State()
        login = Login(.init(status: { state.status }, turn: { state.status = $0 ? .enabled : .notRegistered }))
        self.state = state
        controls = Controls(dive, setup, phone, features: features, place: place, login: login) {}
        window = controls.make()
        dive.connect()
    }

    private final class State { var status = SMAppService.Status.notRegistered }
    private let state: State

    deinit {
        for key in Set(before.keys).union(UserDefaults.standard.dictionaryRepresentation().keys) where Self.mine(key) { UserDefaults.standard.set(before[key], forKey: key) }
        try? FileManager.default.removeItem(at: home)
    }

    /// It looks like the window that somebody works in.
    private final class Front: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        // The switches ask for this too, and are grey without it.
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasKeyAppearance() -> Bool { true }
        @objc func _hasMainAppearance() -> Bool { true }
    }

    private func settle(_ seconds: Double = 0.1, _ other: NSWindow? = nil) async {
        let window = other ?? window
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .seconds(seconds))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: Pictures

    /// Looks at every section. With FASTDIVE_PANEL=<folder> the pictures stay there, for eyes.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func everySectionIsDrawn(_ look: NSAppearance.Name) async throws {
        // Only the app in front has switches with a colour.
        let (active, looks) = (class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive))!, class_getInstanceMethod(Front.self, #selector(getter: Front.isKeyWindow))!)
        method_exchangeImplementations(active, looks)
        defer { method_exchangeImplementations(active, looks) }
        let window = Front(contentRect: .zero, styleMask: self.window.styleMask, backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.contentViewController = NSHostingController(rootView: ControlsView(place: place, dive: dive, setup: setup, phone: phone, features: features, login: login)
            .environment(\.controlActiveState, .key))
        window.setContentSize(ControlsView.size)
        window.appearance = NSAppearance(named: look)
        for pane in Controls.Pane.allCases {
            place.pane = pane
            await settle(0.25, window)
            let view = try #require(window.contentView?.superview)
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            #expect(picture.pixelsWide >= 780)
            guard let folder = ProcessInfo.processInfo.environment["FASTDIVE_PANEL"] else { continue }
            try picture.representation(using: .png, properties: [:])!.write(to: URL(filePath: folder).appending(path: "\(pane.rawValue)-\(look == .aqua ? "light" : "dark").png"))
        }
    }

    // MARK: Live

    /// Whether a view that shows `read` is drawn anew after `does`.
    private func isSeen(_ read: () -> Void, _ does: () -> Void) -> Bool {
        final class Hit: @unchecked Sendable { var hit = false }
        let hit = Hit()
        withObservationTracking(read) { hit.hit = true }
        does()
        return hit.hit
    }

    /// Every switch in the lines of a feature, also those inside of others.
    private func switches(_ offers: [Offer]) -> [(name: String, on: Bool, turn: () -> Void)] {
        offers.flatMap { offer -> [(name: String, on: Bool, turn: () -> Void)] in
            switch offer.kind {
            case .turns(let on, let turn): [(offer.name, on, turn)]
            case .picks(let all), .holds(let all): switches(all)
            default: []
            }
        }
    }

    /// The menu, the voice and the panel turn the same thing, so the panel has to see it when another one does.
    @Test func everySwitchOfAFeatureIsLive() throws {
        phone.start()
        defer { phone.stop() }
        var names: [String] = []
        for feature in features {
            for one in switches(feature.offers) {
                let seen = isSeen({ _ = feature.offers }) { one.turn() }
                let now = try #require(switches(feature.offers).first { $0.name == one.name })
                // One of a few that is on already stays on.
                if now.on == one.on { #expect(one.on, "\(one.name)") } else { #expect(seen, "\(one.name)") }
                names.append(one.name)
            }
        }
        #expect(names.contains("Read Dialogs to Me") && names.contains("Keep a History"), "\(names)")
        #expect(Set(names).count == names.count, "One stands there twice: \(names)")
    }

    @Test func theSwitchesOfFastdiveAreLive() {
        #expect(isSeen({ _ = dive.careful }) { dive.careful = true })
        #expect(isSeen({ _ = dive.narrow }) { dive.narrow = true })
        #expect(isSeen({ _ = dive.always }) { dive.always = false })
        #expect(isSeen({ _ = dive.formal }) { dive.formal = true })
        #expect(isSeen({ _ = dive.status }) { dive.brain = .codex })
    }

    @Test func theMicrophoneIsLive() {
        let all = Microphones()
        #expect(isSeen({ _ = all.chosen }) { all.choose("gone", for: dive.voice) })
        #expect(all.chosen == "gone" && Microphone.chosen == "gone")
        // It is not here now, and its choice still stands in the list.
        #expect(all.all.contains { $0.id == "gone" })
        all.choose(nil, for: dive.voice)
        #expect(all.chosen == nil && Microphone.chosen == nil && !all.all.contains { $0.id == "gone" })
    }

    /// The person can change it in System Settings while the window is open.
    @Test func openAtLoginIsWhatMacOSSays() {
        #expect(!login.on)
        login.on = true
        #expect(state.status == .enabled && login.on)
        state.status = .notRegistered
        #expect(isSeen({ _ = login.on }) { login.look() })
        #expect(!login.on)
        state.status = .requiresApproval
        login.look()
        #expect(login.on && login.waits)
    }

    @Test func aLoginThatFailsSaysSo() {
        struct No: LocalizedError { var errorDescription: String? { "not signed" } }
        let login = Login(.init(status: { .notRegistered }, turn: { _ in throw No() }))
        login.on = true
        #expect(!login.on && login.problem?.contains("not signed") == true)
    }

    // MARK: Reset

    @Test func resetPutsTheSettingsBack() throws {
        let store = UserDefaults.standard
        (dive.always, dive.formal, dive.aloud, dive.careful, dive.show, dive.hearsYes, dive.narrow) = (false, true, false, true, true, false, true)
        Microphone.chosen = "gone"
        for (key, value) in ["model.claude": "a", "voice.pace": "b", "voice.natural.off": "c", "other.host": "https://models.example", "model.other": "d"] { store.set(value, forKey: key) }
        dive.brain = .codex
        login.on = true
        var voices = 0
        Reset.all(dive, setup, features, login) { voices += 1 }
        #expect(dive.always && !dive.formal && dive.aloud && !dive.careful && !dive.show && dive.hearsYes && !dive.narrow)
        #expect(Microphone.chosen == nil && dive.brain == .code && !login.on && voices == 1)
        #expect(store.string(forKey: "model.claude") == nil && store.string(forKey: "voice.pace") == nil)
        #expect(self.store.stringArray(forKey: "askApps") ?? [] == [] && self.store.stringArray(forKey: "askSites") ?? [] == [])
        // A key belongs to its address, and both stay.
        #expect(store.string(forKey: "other.host") == "https://models.example" && store.string(forKey: "model.other") == "d" && store.string(forKey: "voice.natural.off") == "c")
        let routines = try #require(features.compactMap { $0 as? Routines }.first)
        #expect(routines.list.count == 2)
    }

    // MARK: Keys

    private func press(_ key: Int, _ sign: String, _ flags: NSEvent.ModifierFlags = .command, in other: NSWindow? = nil) -> Bool {
        let window = other ?? window
        return window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                          characters: sign, charactersIgnoringModifiers: sign, isARepeat: false, keyCode: UInt16(key))!)
    }

    /// Each time with a new window, because one closes only once.
    private func closes(_ does: (NSWindow) -> Void) -> Bool {
        let window = controls.make()
        final class Hit: @unchecked Sendable { var hit = false }
        let hit = Hit()
        let watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in hit.hit = true }
        defer { NotificationCenter.default.removeObserver(watch) }
        does(window)
        return hit.hit
    }

    @Test func theNumbersChangeTheSection() {
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8]
        for (i, pane) in Controls.Pane.allCases.enumerated() {
            place.pane = pane == .brain ? .about : .brain
            #expect(press(keys[i], "\(i + 1)") && place.pane == pane)
        }
        #expect(!press(kVK_ANSI_9, "9") && place.pane == .about)
        // The keys of another keyboard have other signs, and are in the same places.
        #expect(press(kVK_ANSI_2, "é") && place.pane == .voice)
        #expect(!press(kVK_ANSI_3, "3", [.command, .shift]) && place.pane == .voice)
    }

    @Test func itClosesByKey() {
        #expect(closes { _ = press(kVK_ANSI_W, "w", in: $0) })
        #expect(closes { $0.cancelOperation(nil) })
        #expect(!closes { _ = press(kVK_ANSI_W, "w", [], in: $0) })
    }

    @Test func commandCommaOpensIt() throws {
        let app = try #require(AppDelegate().editing().items.first?.submenu)
        #expect(app.items.contains { $0.title == "Control Panel…" && $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command })
    }

    @Test func itOpensWhereItWas() {
        place.pane = .safety
        place.move(1)
        #expect(Controls.Place(store).pane == .features)
        place.pane = .about
        place.move(1)
        #expect(place.pane == .about)
        #expect(window.frameAutosaveName == "Fastdive Control Panel")
        // With the Dock, a laptop of 13 inches has about 750 points.
        #expect(window.contentMinSize.height < 500 && ControlsView.size.height < 700)
    }

    /// Both windows show the permissions, and one of them may close first.
    @Test func theSetupWatchesForBothWindows() {
        setup.open()
        setup.open(for: "panel")
        setup.close()
        #expect(setup.isWatching)
        setup.close(for: "panel")
        #expect(!setup.isWatching)
    }
}
