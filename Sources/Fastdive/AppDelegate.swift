import AppKit
import FastdiveKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let dive = Dive()
    private var stage: Stage!
    private var status: NSStatusItem!
    private lazy var setup = Setup(dive)
    private var setupWindow: NSWindow?
    private lazy var phone = Phone(dive)
    private var phoneWindow: NSWindow?
    private lazy var controls = Controls(dive, setup, phone, features: features, openPhone: { [unowned self] in openPhone() }) { [unowned self] in if NSApp.mainMenu == nil { NSApp.mainMenu = editing() } }
    /// The person has been through the setup, so what is missing later is for the control panel.
    private var started = false
    /// They stand in the menu in this order.
    private lazy var features: [Feature] = {
        let routines = Routines(dive), history = History(dive), away = Away(dive, phone), jobs = Jobs(dive)
        let helpers = Helpers(dive, place: .init(texts: { [unowned away] in away.reaches }))
        // What somebody asked for by text or in a call goes back to them, wherever they are by then.
        routines.onNews = { [phone] text, remote in if remote { phone.bring(news: text) } }
        phone.recent = { [unowned history] in history.recent(3) }
        let all: [Feature] = [
            Tour(dive, icon: { [unowned self] in status.button?.window }), Dictation(dive), Prompts(dive), Keep(dive), routines, jobs, helpers, away, history,
            SpokenSettings(dive) { [unowned self] in controls.show($0) },
        ]
        // They look at the words after all others, because a voice or a place where it always asks is a setting of its own.
        let ways = Ways(dive, open: { [unowned self] in controls.show($0) })
        jobs.wants = { [unowned ways] in ways.lines }
        return all + [ways]
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        // Before there is any window that could be clicked.
        Own.icon = { [unowned self] in status?.button?.window }
        Own.guardWindows()
        stage = Stage(dive)
        dive.onSetup = { [unowned self] in if started { controls.show(Self.allowed ? .brain : .permissions) } else { showSetup() } }

        // A new icon starts at the far left, where a full menu bar hides it. This one starts near the clock.
        UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position Fastdive": 260])
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.autosaveName = "Fastdive"
        let glyph = Bundle.main.image(forResource: "MenuBar")
        glyph?.isTemplate = true
        glyph?.size = NSSize(width: 18, height: 18)
        status.button?.image = glyph ?? NSImage(systemSymbolName: "face.smiling", accessibilityDescription: nil)
        status.button?.setAccessibilityLabel("Fastdive")
        status.menu = NSMenu()
        status.menu?.delegate = self

        HotKey.register(down: { [unowned self] in dive.press() }, up: { [unowned self] in dive.release() })
        _ = features
        dive.connect()
        phone.open()
        if !Self.allowed {
            showSetup()
            return
        }
        fetch()
        started = true
        // `--args -quiet 1` starts a copy for a test with a closed ear.
        if !startedAtLogin, !UserDefaults.standard.bool(forKey: "quiet") { dive.listen() }
        features.forEach { $0.begin() }
    }

    private static var allowed: Bool { Rights.hands && Rights.eyes && Voice.allowed }

    /// Gets the natural voice if it is wanted and not here.
    private func fetch() { if dive.aloud { Speaks.own.fetch() } }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        dive.listen()
        return false
    }

    private var startedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: Setup

    private func showSetup() {
        if setupWindow == nil {
            NSApp.mainMenu = editing()
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Fastdive"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let view = NSHostingController(rootView: SetupView(dive: dive, setup: setup) { [unowned self, unowned w] in
                w.close()
                NSApp.hide(nil)
                fetch()
                started = true
                dive.listen()
                features.forEach { $0.begin() }
            })
            // The window grows and shrinks with the field for a key.
            view.sizingOptions = .preferredContentSize
            w.contentViewController = view
            w.setContentSize(w.contentViewController!.view.fittingSize)
            w.center()
            setupWindow = w
        }
        setup.open()
        // The tour comes right after this, and should have its voice by then.
        fetch()
        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ note: Notification) { if note.object as? NSWindow == setupWindow { setup.close() } }

    /// The helper for calls has to free the line, which takes a moment.
    func applicationWillTerminate(_ note: Notification) {
        dive.letGo()
        phone.calls.stop()
    }

    @objc private func openPhone() {
        if phoneWindow == nil {
            if NSApp.mainMenu == nil { NSApp.mainMenu = editing() }
            let view = NSHostingController(rootView: PhoneView(phone: phone, form: PhoneForm()))
            view.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: view)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.title = "Phone Line"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.center()
            phoneWindow = w
        }
        phoneWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func phoneOn() { phone.wanted.toggle() }

    /// This app has no menu bar, but Command-V in a text field works only with such a menu.
    func editing() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let app = NSMenu(title: "Fastdive")
        add(app, "Control Panel…", #selector(openPanel)).keyEquivalent = ","
        let menu = NSMenu()
        menu.addItem(withTitle: "Fastdive", action: nil, keyEquivalent: "").submenu = app
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return menu
    }

    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: dive.status, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if dive.phase == .working { add(menu, "Stop", #selector(stop)) }
        let ask = add(menu, "Talk to Fastdive", #selector(ask))
        ask.keyEquivalent = "d"
        ask.keyEquivalentModifierMask = [.control, .option]
        add(menu, "Start Over", #selector(forget))
        menu.addItem(.separator())
        add(menu, "Always Listen", #selector(always), on: dive.always)
        if dive.always { add(menu, "Focus Mode: Only When I Say “Fastdive”", #selector(formal), on: dive.formal) }
        add(menu, "Speak Its Answers", #selector(aloud), on: dive.aloud)
        menu.addItem(withTitle: "Thinks With", action: nil, keyEquivalent: "").submenu = brains()
        if phone.ready { add(menu, "Answer My Phone Line", #selector(phoneOn), on: phone.wanted) }
        menu.addItem(.separator())
        features.forEach { $0.add(to: menu) }
        menu.addItem(.separator())
        // All that is set once and then stays is in there.
        add(menu, "Control Panel…", #selector(openPanel)).keyEquivalent = ","
        if !started { add(menu, "Setup…", #selector(openSetup)) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Fastdive", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, on: Bool = false) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    private func brains() -> NSMenu {
        let menu = NSMenu()
        for brain in Brain.allCases {
            add(menu, brain.name, #selector(think), on: dive.brain == brain).representedObject = brain
        }
        return menu
    }

    @objc private func think(_ item: NSMenuItem) {
        guard let brain = item.representedObject as? Brain else { return }
        setup.think(with: brain)
        if brain.lacksKey { dive.setUp() }
    }

    @objc private func always() { dive.always.toggle() }
    @objc private func formal() { dive.formal.toggle() }
    @objc private func aloud() {
        dive.aloud.toggle()
        fetch()
    }
    @objc private func ask() { dive.listen() }
    @objc private func stop() { dive.stop() }
    @objc private func forget() { dive.forget() }
    @objc private func openSetup() { dive.setUp() }
    @objc private func openPanel() { controls.show() }
}

extension Dive {
    /// How things are, in a few words. It is the first line of the menu.
    var status: String {
        switch link {
        case .ready: !ready ? "Needs your permission" : voice.problem ?? (voice.open ? formal ? "Focus mode: listening for “Fastdive”" : "Listening" : "Connected to \(brain.name)")
        case .checking, .starting: "Connecting to \(brain.name)…"
        case .missing: "\(brain.name) \(brain.isProgram ? "is not installed" : brain == .other ? "is missing" : "needs a key")"
        case .signedOut: "\(brain.name) \(brain.isProgram ? "is signed out" : "does not accept the key")"
        case .offline: "\(brain.name) does not start"
        }
    }
}
