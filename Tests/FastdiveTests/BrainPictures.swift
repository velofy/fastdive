import AppKit
@testable import Fastdive
@testable import FastdiveKit
import SwiftUI
import Testing

/// Pictures of the section "Thinks With" and of the setup window, in light and dark. No window comes
/// up. They are for eyes, so they are made only on request:
///
///   FASTDIVE_PANES=<folder> swift test --filter BrainPictures
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FASTDIVE_PANES"] != nil))
struct BrainPictures {
    private static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FASTDIVE_PANES"] ?? "/tmp")
    private static let only = ProcessInfo.processInfo.environment["FASTDIVE_PANES_ONLY"]

    private func setup(_ brain: Brain = .code, _ link: Dive.Link = .ready, keys: Set<Brain> = [], codex: ClaudeCode.State = .ready, wrong: String? = nil, models: [Model] = [], slow: Bool = false, near: [String] = []) -> (Dive, Setup) {
        UserDefaults.standard.set(brain.rawValue, forKey: "brain")
        let dive = Dive(trial: Trial())
        var ways = Setup.Ways.quiet
        ways.link = link
        ways.program = { $0 == .code ? (.ready, "/usr/local/bin/claude") : (codex, codex == .missing ? nil : "/usr/local/bin/codex") }
        var keys = keys
        ways.has = { keys.contains($0) }
        ways.test = { _, _ in
            if slow { try? await Task.sleep(for: .seconds(60)) }
            return wrong
        }
        ways.save = {
            keys.insert($1)
            return true
        }
        ways.remove = { _ in }
        ways.offers = { _ in models }
        ways.ask = { _, _ in (models, wrong) }
        ways.near = { near.map { .init(name: $0, address: URL(string: "http://127.0.0.1:\($0 == "Ollama" ? 11434 : 1234)/v1")!, models: models) } }
        return (dive, Setup(dive, ways: ways))
    }

    /// It looks like the window that somebody works in.
    private final class Front: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        // Buttons ask for this too, and are grey without it.
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasKeyAppearance() -> Bool { true }
        @objc func _hasMainAppearance() -> Bool { true }
    }

    /// Draws a view the way a window would, in both looks.
    private func draw(_ name: String, width: CGFloat? = 584, _ view: some View) async throws {
        if let only = Self.only, !name.contains(only) { return }
        // Only the app in front has buttons with a colour.
        let (active, looks) = (class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive))!, class_getInstanceMethod(Front.self, #selector(getter: Front.isKeyWindow))!)
        method_exchangeImplementations(active, looks)
        defer { method_exchangeImplementations(active, looks) }
        // The first one stays until the second one is drawn. What goes away closes what was open.
        var windows: [NSWindow] = []
        for dark in [false, true] {
            let host = NSHostingView(rootView: view.frame(width: width).background(.background).tint(name.hasPrefix("setup") ? nil : .fastdive).environment(\.controlActiveState, .key))
            let window = Front(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            windows.append(window)
            window.setContentSize(host.fittingSize)
            // What a view asks for when it appears needs a moment.
            try await Task.sleep(for: .milliseconds(350))
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            let size = host.bounds.size
            let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            image.size = size
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: Self.folder.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
            print(name, dark ? "dark" : "light", size)
        }
    }

    private func pane(_ name: String, _ made: (Dive, Setup)) async throws {
        try await draw(name, BrainPane(dive: made.0, setup: made.1).padding(32))
    }

    @Test func panes() async throws {
        let before = UserDefaults.standard.string(forKey: "brain")
        defer { UserDefaults.standard.set(before, forKey: "brain") }
        try await pane("1-connected", setup(keys: [.claude]))
        try await pane("2-needs-key", setup(.openai, .missing))
        let wrong = setup(keys: [.claude], wrong: "OpenAI does not accept this key.")
        wrong.1.look(at: .openai)
        wrong.1.key = "x"
        wrong.1.tryKey(switching: false)
        try await Task.sleep(for: .milliseconds(100))
        try await pane("3-wrong-key", wrong)
        let checking = setup(slow: true)
        checking.1.look(at: .gemini)
        checking.1.key = "x"
        checking.1.tryKey(switching: false)
        try await pane("4-checking", checking)
        let missing = setup(codex: .missing)
        missing.1.look(at: .codex)
        try await pane("5-not-installed", missing)
        try await pane("6-signed-out", setup(.code, .signedOut))
        let went = setup()
        went.1.look(at: .openai)
        went.1.key = "sk-ant-x"
        went.1.tryKey(switching: false)
        try await Task.sleep(for: .milliseconds(100))
        try await pane("7-key-went", went)
    }

    @Test func models() async throws {
        let before = UserDefaults.standard.string(forKey: "brain")
        defer { UserDefaults.standard.set(before, forKey: "brain") }
        let many = (1...60).map { Model("maker/model-\($0)-instruct", "Model \($0)", sees: $0 % 3 == 0) }
        let made = setup(.openai, keys: [.openai], models: many)
        let finder = made.1.finder
        finder.start(made.1.known(.openai), now: Brain.openai.pick)
        try await draw("8-models-short", width: 350, ModelList(setup: made.1, finder: finder, brain: .openai))
        finder.widen()
        try await draw("8-models-long", width: 350, ModelList(setup: made.1, finder: finder, brain: .openai))
        finder.text = "gpt nothing"
        try await draw("8-models-none", width: 350, ModelList(setup: made.1, finder: finder, brain: .openai))
        let plan = setup()
        plan.1.finder.start(plan.1.known(.code), now: Brain.code.pick, more: false)
        try await draw("8-models-plan", width: 350, ModelList(setup: plan.1, finder: plan.1.finder, brain: .code))
        let codex = setup()
        codex.1.finder.start(codex.1.known(.codex), now: Brain.codex.pick)
        try await draw("8-models-codex", width: 350, ModelList(setup: codex.1, finder: codex.1.finder, brain: .codex))
        let unsure = setup(.groq, keys: [.groq], models: [Model("moonshotai/kimi-k3-instruct", "kimi-k3-instruct", sees: false), Model("meta-llama/llama-5-maverick-17b-128e-instruct", "llama-5-maverick-17b-128e-instruct", sees: false)])
        unsure.1.finder.start(unsure.1.known(.groq), now: Brain.groq.pick)
        unsure.1.finder.widen()
        try await draw("8-models-unsure", width: 350, ModelList(setup: unsure.1, finder: unsure.1.finder, brain: .groq))
        Brain.together.choose(Model("zai-org/GLM-5.3-Flash", "GLM-5.3 Flash", sees: false))
        defer { Brain.together.choose(Brain.together.models[0]) }
        try await pane("2-blind", setup(.together, keys: [.together]))
    }

    @Test func address() async throws {
        let empty = setup()
        empty.1.look(at: .other)
        try await draw("9-address", BrainPane(dive: empty.0, setup: empty.1).padding(32))
        let near = setup(near: ["Ollama", "LM Studio"])
        try await draw("9-near", BrainPane(dive: near.0, setup: near.1).padding(32))
        let known = setup(models: [Model("qwen3.5:9b", "qwen3.5:9b"), Model("gpt-oss:20b", "gpt-oss:20b", sees: false)])
        known.1.look(at: .other)
        known.1.address.host = "http://localhost:11434"
        known.1.tryAddress()
        try await Task.sleep(for: .milliseconds(100))
        try await draw("9-address-known", BrainPane(dive: known.0, setup: known.1).padding(32))
        UserDefaults.standard.set("http://127.0.0.1:11434/v1", forKey: "other.host")
        Brain.other.choose(Model("qwen3.5:9b", "qwen3.5:9b"))
        let before = UserDefaults.standard.string(forKey: "brain")
        defer {
            Brain.other.choose(Model("", "", sees: false))
            UserDefaults.standard.removeObject(forKey: "other.host")
            UserDefaults.standard.set(before, forKey: "brain")
        }
        let used = setup(.other, keys: [.other])
        try await draw("9-address-used", BrainPane(dive: used.0, setup: used.1).padding(32))
        try await draw("setup-6-address", width: nil, SetupView(dive: used.0, setup: used.1) {})
    }

    @Test func first() async throws {
        let before = UserDefaults.standard.string(forKey: "brain")
        defer { UserDefaults.standard.set(before, forKey: "brain") }
        let ready = setup()
        try await draw("setup-1-connected", width: nil, SetupView(dive: ready.0, setup: ready.1) {})
        let key = setup()
        key.1.ask()
        try await draw("setup-2-key", width: nil, SetupView(dive: key.0, setup: key.1) {})
        let gemini = setup(.gemini, .missing)
        try await draw("setup-4-gemini", width: nil, SetupView(dive: gemini.0, setup: gemini.1) {})
        let deep = setup(.deepseek, .missing)
        try await draw("setup-4-deepseek", width: nil, SetupView(dive: deep.0, setup: deep.1) {})
        let used = setup(.deepseek, keys: [.deepseek])
        try await draw("setup-5-key-works", width: nil, SetupView(dive: used.0, setup: used.1) {})
        let missing = setup(.codex, .missing)
        try await draw("setup-3-missing", width: nil, SetupView(dive: missing.0, setup: missing.1) {})
    }
}
