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
    private let speaks: Speaks
    private let controls: Controls
    private let login: Login
    private let window: NSWindow
    /// All windows stay until the end, as the one of the app does. SwiftUI can still have work for one
    /// after its test, and stops the process if it is gone.
    private static var kept: [NSWindow] = []
    /// The defaults of the tests, to put back what a test changed.
    private let before: [String: Any]
    private static let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName

    private nonisolated static func mine(_ key: String) -> Bool {
        ["always", "formal", "aloud", "show", "hearsYes", "careful", "narrow", "pace", "brain", "microphone", "voice", "agentsDone", "line"].contains(key)
            || ["away.", "NSWindow Frame Fastdive"].contains { key.hasPrefix($0) }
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
        store.set(["Use Apple Mail for email", "Answer me in Hindi"], forKey: "ways")
        let keep = Keep(dive)
        keep.folder = home.appending(path: "Kept")
        let helpers = Helpers(dive, place: .init(home: home, hook: URL(filePath: "/usr/bin/true")))
        features = [Tour(dive), Dictation(dive), Prompts(dive, mac: .init(front: { .init(pid: 9, bundle: "com.apple.Notes", name: "Notes") }), store: store), keep,
                    Routines(dive, file: home.appending(path: "routines.json")), Jobs(dive, root: home), helpers, Away(dive, phone), History(dive, in: home.appending(path: "history.jsonl"), store: store), Ways(dive, store: store, browser: { "Safari" })]
        speaks = Speaks.trial()
        place = Controls.Place(store, speaks: speaks)
        let state = State()
        login = Login(.init(status: { state.status }, turn: { state.status = $0 ? .enabled : .notRegistered }))
        self.state = state
        controls = Controls(dive, setup, phone, features: features, place: place, login: login) {}
        // Only one at a time can have the name under which macOS keeps its place.
        Self.kept.forEach { $0.setFrameAutosaveName("") }
        window = controls.make()
        Self.kept.append(window)
        dive.connect()
    }

    private final class State { var status = SMAppService.Status.notRegistered }
    private let state: State

    deinit {
        for key in Set(before.keys).union(UserDefaults.standard.dictionaryRepresentation().keys) where Self.mine(key) { UserDefaults.standard.set(before[key], forKey: key) }
        UserDefaults.standard.removePersistentDomain(forName: "fastdive-panel-test")
        try? FileManager.default.removeItem(at: home)
    }

    private func settle(_ seconds: Double = 0.1) async {
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .seconds(seconds))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: Pictures

    /// On a picture, the window looks like the one in front.
    private final class Front: ControlsWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc(_hasActiveAppearance) func active() -> Bool { true }
        @objc(_hasActiveControls) func controls() -> Bool { true }
    }

    /// Looks at every section. With FASTDIVE_PANEL=<folder> the pictures stay there, for eyes.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func everySectionIsDrawn(_ look: NSAppearance.Name) async throws {
        if ProcessInfo.processInfo.environment["FASTDIVE_PANEL"] != nil { object_setClass(window, Front.self) }
        // Such as 780x1400, to see all of a long section.
        let size = ProcessInfo.processInfo.environment["FASTDIVE_PANEL_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
        window.setContentSize(size.count == 2 ? NSSize(width: size[0], height: size[1]) : ControlsView.size)
        window.appearance = NSAppearance(named: look)
        for pane in Controls.Pane.allCases {
            place.pane = pane
            try await draw(pane.rawValue, look)
            if pane == .brain {
                setup.look(at: .openai)
                try await draw("brain-openai", look)
                setup.look(at: nil)
            }
            guard pane == .voice else { continue }
            // A company to look at, and one that lost its key.
            speaks.look(at: .openai)
            try await draw("voice-openai", look)
            speaks.speak(with: .openai)
            try await draw("voice-silent", look)
            speaks.find = { $0.own }
            speaks.look()
            try await draw("voice-ready", look)
            speaks.find = { _ in nil }
            speaks.speak(with: .natural)
        }
    }

    private func draw(_ name: String, _ look: NSAppearance.Name) async throws {
        await settle(0.25)
        let view = try #require(window.contentView?.superview)
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        #expect(picture.pixelsWide >= 680)
        guard let folder = ProcessInfo.processInfo.environment["FASTDIVE_PANEL"] else { return }
        try picture.representation(using: .png, properties: [:])!.write(to: URL(filePath: folder).appending(path: "\(name)-\(look == .aqua ? "light" : "dark").png"))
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
        #expect(isSeen({ _ = dive.pace }) { dive.pace = .calm })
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
        (dive.always, dive.formal, dive.aloud, dive.careful, dive.show, dive.hearsYes, dive.narrow) = (false, true, false, true, true, false, true)
        Microphone.chosen = "gone"
        for (key, value) in ["model.claude": "a", "voice.pace": "b", "voice.natural.off": "c", "other.host": "https://models.example", "model.other": "d"] { store.set(value, forKey: key) }
        dive.brain = .codex
        dive.pace = .fast
        login.on = true
        var voices = 0
        Reset.all(dive, setup, features, login, store: store) { voices += 1 }
        #expect(dive.always && !dive.formal && dive.aloud && !dive.careful && !dive.show && dive.hearsYes && !dive.narrow && dive.pace == .balanced)
        #expect(Microphone.chosen == nil && dive.brain == .code && !login.on && voices == 1)
        #expect(store.string(forKey: "model.claude") == nil && store.string(forKey: "voice.pace") == nil)
        #expect(store.stringArray(forKey: "askApps") ?? [] == [] && store.stringArray(forKey: "askSites") ?? [] == [])
        #expect(try #require(features.compactMap { $0 as? Ways }.first).lines == [] && store.stringArray(forKey: "ways") == nil && Reset.words.contains("your instructions"))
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
        Self.kept.append(window)
        final class Hit: @unchecked Sendable { var hit = false }
        let hit = Hit()
        let watch = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in hit.hit = true }
        defer { NotificationCenter.default.removeObserver(watch) }
        does(window)
        return hit.hit
    }

    @Test func theNumbersChangeTheSection() {
        let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, pane) in Controls.Pane.allCases.enumerated() {
            place.pane = pane == .brain ? .about : .brain
            #expect(press(keys[i], "\(i + 1)") && place.pane == pane)
        }
        #expect(!press(kVK_ANSI_0, "0") && place.pane == .about)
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

    // MARK: Back

    @Test func backGoesWhereOneWas() {
        #expect(place.behind == nil && !place.back())
        place.go(.voice)
        place.go(.safety)
        #expect(place.behind == .voice)
        #expect(press(kVK_ANSI_LeftBracket, "[") && place.pane == .voice)
        // What Back leaves is not where the next Back goes.
        #expect(place.behind == .brain && place.back() && place.pane == .brain && place.behind == nil)
        #expect(!press(kVK_ANSI_LeftBracket, "["))
        #expect(Controls.Place(store, speaks: speaks).pane == .brain)
        place.go(.about)
        controls.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(place.behind == nil && place.pane == .about)
    }

    /// Somebody chose a company without a key, and found no way back.
    @Test func toLookAtAVoiceChangesNothing() {
        place.go(.voice)
        for leave in [{ _ = self.place.back() }, { self.window.cancelOperation(nil) }, { self.place.go(.voice) }, { self.place.go(.safety) }] {
            place.go(.voice)
            speaks.look(at: .openai)
            #expect(place.page == .openai && place.behind == .voice && speaks.asksKey && speaks.shown == .openai)
            #expect(speaks.tongue == .natural && Tongue.chosen == .natural && !speaks.lacksKey)
            speaks.key = "half a k"
            leave()
            #expect(place.page == nil && speaks.looking == nil && speaks.key.isEmpty && Tongue.chosen == .natural)
        }
        #expect(place.pane == .safety && place.behind == .voice)
        // With a key it can be used, and only the button does that.
        speaks.find = { $0.own }
        speaks.look(at: .google)
        #expect(!speaks.asksKey && Tongue.chosen == .natural)
        speaks.speak(with: .google)
        #expect(speaks.looking == nil && Tongue.chosen == .google)
        // The one in use is no page.
        speaks.look(at: .google)
        #expect(speaks.looking == nil)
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

    /// Some things work only in a window that macOS knows. Nobody can see or touch this one.
    private func ghost() async {
        (window.alphaValue, window.ignoresMouseEvents) = (0, true)
        window.orderBack(nil)
        await settle(0.4)
    }

    /// Tab goes through every control and through the sections, whatever macOS is set to.
    @Test func tabReachesEverything() async {
        await ghost()
        Keys.own.move = true
        defer { Keys.own.move = false }
        for (pane, all) in [(Controls.Pane.listening, 4), (.safety, 7), (.about, 6)] {
            place.pane = pane
            await settle(0.4)
            var seen: Set<ObjectIdentifier> = []
            for _ in 0..<all {
                window.selectNextKeyView(nil)
                await settle(0.1)
                guard let view = window.firstResponder as? NSView else { continue }
                seen.insert(ObjectIdentifier(view))
                let place = view.convert(view.bounds, to: nil)
                #expect(place.minY >= 0 && place.maxY <= window.frame.height, "It is out of sight in \(pane)")
            }
            #expect(seen.count == all, "\(pane)")
        }
        window.orderOut(nil)
    }

    /// What VoiceOver gets from the window.
    private func parts(_ from: NSObject? = nil) -> [NSObject] {
        guard let from = from ?? window.contentView else { return [] }
        return [from] + (Self.get(from, "accessibilityChildren") as? [NSObject] ?? []).flatMap { parts($0) }
    }

    private static func get(_ part: NSObject, _ name: String) -> Any? { part.responds(to: Selector((name))) ? part.value(forKey: name) : nil }

    private func part(_ name: String, _ role: String) -> NSObject? {
        parts().first { Self.get($0, "accessibilityLabel") as? String == name && Self.get($0, "accessibilityRole") as? String == role }
    }

    private func isOn(_ name: String) -> Bool? { part(name, "AXCheckBox").flatMap { (Self.get($0, "accessibilityValue") as? NSNumber)?.boolValue } }

    /// SwiftUI says it only to somebody who asks.
    private func askLikeVoiceOver(_ on: Bool) { _ = NSApplication.shared.perform(Selector(("accessibilitySetValue:forAttribute:")), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }

    @Test func voiceOverReadsNamesAndStates() async throws {
        askLikeVoiceOver(true)
        defer { askLikeVoiceOver(false) }
        await ghost()
        for pane in Controls.Pane.allCases {
            place.pane = pane
            await settle(0.3)
            #expect(part(pane.name, "AXHeading") != nil && part(pane.name, "AXButton") != nil, "\(pane)")
            // Nothing that one can press is without a name.
            for one in parts() where ["AXCheckBox", "AXPopUpButton"].contains(Self.get(one, "accessibilityRole") as? String) {
                #expect((Self.get(one, "accessibilityLabel") as? String)?.isEmpty == false, "\(pane)")
            }
        }
        place.pane = .safety
        await settle(0.3)
        #expect(part("Remove Mail", "AXButton") != nil)
        window.orderOut(nil)
    }

    /// The whole way: from the menu or the voice to the open window, and from the window back.
    @Test func theOpenWindowGoesWithTheRest() async throws {
        askLikeVoiceOver(true)
        defer { askLikeVoiceOver(false) }
        place.pane = .safety
        await ghost()
        #expect(isOn("Ask Before Every Action") == false)
        dive.careful = true
        await settle(0.3)
        #expect(isOn("Ask Before Every Action") == true)
        let one = try #require(part("Ask Before Every Action", "AXCheckBox"))
        _ = one.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        await settle(0.3)
        #expect(!dive.careful && isOn("Ask Before Every Action") == false)
        // One that stands in a feature.
        let prompts = try #require(features.compactMap { $0 as? Prompts }.first)
        place.pane = .features
        await settle(0.3)
        let before = try #require(isOn("Read Dialogs to Me") as Bool?)
        prompts.reads.toggle()
        await settle(0.3)
        #expect(isOn("Read Dialogs to Me") == !before)
        window.orderOut(nil)
    }
}
