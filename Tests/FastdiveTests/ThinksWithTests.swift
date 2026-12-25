import AppKit
@testable import Fastdive
@testable import FastdiveKit
import SwiftUI
import Testing

extension Setup.Ways {
    /// Nobody is asked, and the keychain, the programs and this Mac are left alone.
    static var quiet: Setup.Ways {
        var ways = Setup.Ways()
        ways.terminal = { _ in }
        ways.program = { _ in (.missing, nil) }
        ways.has = { $0 == .other && Elsewhere.host != nil }
        ways.test = { _, _ in "Nobody was asked." }
        ways.save = { _, _ in false }
        ways.remove = { _ in }
        ways.offers = { _ in [] }
        ways.ask = { _, _ in ([], "Nobody was asked.") }
        ways.near = { [] }
        ways.keep = { _, _, _ in false }
        ways.forget = {}
        return ways
    }
}

/// What the person does about what Fastdive thinks with. No company, keychain or program is real.
@MainActor
@Suite(.serialized)
final class ThinksWithTests {
    /// The companies, the keychain and this Mac, and all that they were asked.
    @MainActor
    private final class World {
        var keys: [Brain: String] = [:]
        /// What a company says about a key. Without it, the key is good.
        var wrong: [Brain: String] = [:]
        var tested: [String] = []
        var offered: [Brain] = []
        var asked: [String] = []
        var models: [Model] = []
        var programs: [Brain: ClaudeCode.State] = [.code: .ready, .codex: .missing]
        var looked: [Brain] = []
        var near: [Elsewhere.Program] = []
        var kept: [String] = []
        var shut = false
        /// Checks wait until `go`.
        var slow = false
        private var waiting: [() -> Void] = []

        func pause() async { if slow { await withCheckedContinuation { then in waiting.append { then.resume() } } } }
        /// Lets this many of them answer, once they are there.
        func go(_ count: Int = 1) async {
            for _ in 0..<400 where waiting.count < count { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(waiting.count == count)
            let all = waiting
            waiting = []
            all.forEach { $0() }
        }

        var ways: Setup.Ways {
            var ways = Setup.Ways()
            ways.has = { [self] in $0 == .other ? Elsewhere.host != nil : keys[$0] != nil }
            ways.test = { [self] brain, key in
                tested.append("\(brain): \(key)")
                await pause()
                return wrong[brain]
            }
            ways.save = { [self] key, brain in
                if !shut { keys[brain] = key }
                return !shut
            }
            ways.remove = { [self] in keys[$0] = nil }
            ways.offers = { [self] in
                offered.append($0)
                await pause()
                return models
            }
            ways.ask = { [self] url, key in
                asked.append("\(url.absoluteString) \(key)")
                await pause()
                return (models, wrong[.other])
            }
            ways.near = { [self] in near }
            ways.keep = { [self] url, model, key in
                kept.append("\(url.absoluteString) \(model.id) \(model.sees) \(key)")
                // The real one also moves the key in the keychain, which is not touched here.
                UserDefaults.standard.set(url.absoluteString, forKey: "other.host")
                Brain.other.choose(model)
                return !shut
            }
            ways.forget = {
                UserDefaults.standard.removeObject(forKey: "other.host")
                Brain.other.choose(Model("", "", sees: false))
            }
            ways.program = { [self] in
                looked.append($0)
                return (programs[$0] ?? .missing, "/bin/\($0)")
            }
            ways.terminal = { _ in }
            ways.beat = 0.02
            return ways
        }
    }

    private let world = World()
    private let mac = Trial()
    private let dive: Dive
    private let setup: Setup
    private nonisolated static let names = ["brain", "other.host", "other.sees"] + Brain.allCases.flatMap { ["model.\($0.rawValue)", "sees.\($0.rawValue)"] }
    private nonisolated let before = names.map { UserDefaults.standard.object(forKey: $0) }

    init() {
        for name in Self.names { UserDefaults.standard.removeObject(forKey: name) }
        dive = Dive(trial: mac)
        dive.connect()
        setup = Setup(dive, ways: world.ways)
    }

    deinit { for (name, value) in zip(Self.names, before) { UserDefaults.standard.set(value, forKey: name) } }

    private func soon(_ seconds: Double = 2, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func paste(_ key: String, switching: Bool) async {
        setup.key = key
        setup.tryKey(switching: switching)
        #expect(await soon { !setup.trying })
    }

    // MARK: Looking and switching

    @Test func toLookSwitchesNothingAndSendsNothing() async {
        for brain in Brain.allCases { setup.look(at: brain) }
        #expect(dive.brain == .code && world.tested.isEmpty && world.offered.isEmpty && world.asked.isEmpty)
        // Its long list of models would be a question to a company that nobody chose.
        #expect(await setup.offers(of: .openai) == Brain.openai.models && world.offered.isEmpty)
    }

    @Test func aKeyInThePanelIsKeptAndSwitchesOnlyWhenAsked() async {
        setup.look(at: .openai)
        #expect(setup.state(of: .openai) == .lacksKey)
        await paste(" sk-proj-1\n", switching: false)
        #expect(world.tested == ["openai: sk-proj-1"] && world.keys == [.openai: "sk-proj-1"])
        #expect(setup.key.isEmpty && setup.problem == nil && setup.news != nil)
        #expect(setup.state(of: .openai) == .ready && dive.brain == .code)
        setup.think(with: .openai)
        #expect(dive.brain == .openai && UserDefaults.standard.string(forKey: "brain") == "openai")
        #expect(setup.state(of: .openai) == .used || setup.state(of: .openai) == .connecting)
    }

    @Test func aKeyForTheOneInUseConnectsIt() async {
        setup.think(with: .openai)
        await paste("sk-proj-1", switching: false)
        #expect(dive.brain == .openai && world.keys == [.openai: "sk-proj-1"] && setup.looking == nil)
    }

    // MARK: Whose key it is

    @Test func aKeyGoesToItsOwnCompanyAndSaysSo() async {
        setup.look(at: .openai)
        await paste("sk-ant-1", switching: false)
        #expect(world.tested == ["claude: sk-ant-1"] && world.keys == [.claude: "sk-ant-1"])
        // The person still looks at the other one, so that is where it says so.
        #expect(setup.looking == .openai && setup.went == .claude && setup.news?.contains("Claude API") == true && dive.brain == .code)
    }

    @Test func anUnclearKeyGoesToTheChosenCompany() async {
        setup.look(at: .deepseek)
        await paste("sk-1234", switching: false)
        #expect(world.tested == ["deepseek: sk-1234"])
    }

    @Test func anUnclearKeyGoesNowhereWithoutACompany() async {
        setup.ask()
        await paste("sk-1234", switching: true)
        #expect(world.tested.isEmpty && world.keys.isEmpty && setup.problem != nil && setup.key == "sk-1234")
        setup.look(at: .deepseek)
        await paste("sk-1234", switching: true)
        #expect(world.tested == ["deepseek: sk-1234"] && dive.brain == .deepseek)
    }

    @Test func atTheFirstStartAnyKeyConnects() async {
        setup.ask()
        await paste("AIza1", switching: true)
        #expect(world.keys == [.gemini: "AIza1"] && dive.brain == .gemini && !setup.asking && setup.looking == nil)
    }

    // MARK: Keys that fail

    @Test func aWrongKeyIsNotKept() async {
        world.wrong[.openai] = "OpenAI does not accept this key."
        setup.look(at: .openai)
        await paste("sk-proj-1", switching: true)
        #expect(world.keys.isEmpty && setup.problem == "OpenAI does not accept this key." && dive.brain == .code)
        // It stays in the field, to be put right.
        #expect(setup.key == "sk-proj-1" && setup.looking == .openai)
    }

    @Test func theKeychainCanRefuse() async {
        world.shut = true
        setup.look(at: .openai)
        await paste("sk-proj-1", switching: true)
        #expect(setup.problem?.contains("keychain") == true && dive.brain == .code)
    }

    /// The answer comes when the person has already moved on.
    @Test(arguments: [true, false]) func aLateAnswerCountsForNothing(good: Bool) async {
        world.slow = true
        world.wrong[.openai] = good ? nil : "No."
        for leave in [{ self.setup.look(at: .gemini) }, { self.setup.look(at: nil) }, { self.setup.ask() }, { self.setup.think(with: .codex) }] {
            setup.think(with: .code)
            setup.look(at: .openai)
            setup.key = "sk-proj-1"
            setup.tryKey()
            #expect(setup.trying && setup.key == "sk-proj-1")
            #expect(await soon { world.tested.last == "openai: sk-proj-1" })
            leave()
            let now = (setup.looking, setup.asking, dive.brain)
            #expect(!setup.trying && setup.key.isEmpty)
            await world.go()
            try? await Task.sleep(for: .milliseconds(30))
            #expect(world.keys.isEmpty && setup.problem == nil && setup.news == nil)
            #expect((setup.looking, setup.asking, dive.brain) == now)
        }
    }

    @Test func aSecondKeyDoesNotWaitForTheFirst() async {
        world.slow = true
        setup.look(at: .openai)
        setup.key = "sk-proj-1"
        setup.tryKey()
        setup.look(at: .claude)
        setup.key = "sk-ant-1"
        setup.tryKey()
        await world.go(2)
        #expect(await soon { dive.brain == .claude })
        #expect(world.keys == [.claude: "sk-ant-1"])
    }

    /// Something else than this window switched in the meantime.
    @Test func aLateAnswerDoesNotSwitchBack() async {
        world.slow = true
        setup.look(at: .openai)
        setup.key = "sk-proj-1"
        setup.tryKey()
        dive.brain = .codex
        await world.go()
        #expect(await soon { !setup.trying })
        #expect(dive.brain == .codex && world.keys.isEmpty)
    }

    @Test func aKeyCanGo() async {
        world.keys = [.openai: "a", .claude: "b"]
        setup.open()
        setup.close()
        #expect(setup.state(of: .openai) == .ready)
        setup.removeKey(of: .openai)
        #expect(world.keys == [.claude: "b"] && setup.state(of: .openai) == .lacksKey && dive.brain == .code)
        setup.think(with: .claude)
        setup.removeKey()
        #expect(world.keys.isEmpty && dive.brain == .claude)
    }

    // MARK: Models

    @Test func anotherModelAndBack() async {
        setup.think(with: .openai)
        let big = Model("gpt-big", "Big", sees: false), usual = Brain.openai.models[0]
        world.models = [big, usual]
        // Those that work well come first, and only once.
        #expect(await setup.offers(of: .openai) == Brain.openai.models + [big])
        #expect(world.offered == [.openai])
        setup.pick(big, for: .openai)
        #expect(Brain.openai.pick == "gpt-big" && !Brain.openai.sees && setup.model(of: .openai) == big && setup.known(.openai).last == big)
        setup.pick(usual, for: .openai)
        #expect(UserDefaults.standard.string(forKey: "model.openai") == nil && setup.model(of: .openai) == usual)
    }

    @Test func findsAModelWhileOneTypes() {
        let finder = Finder()
        let few = [Model("u", "Usual"), Model("s", "Strong")]
        finder.start(few, now: "u")
        #expect(finder.found == few && finder.at == "u")
        // The line that opens the long list comes last.
        for _ in 0..<4 { finder.move(1) }
        #expect(finder.at == Finder.more)
        finder.start(few, now: "u", more: false)
        for _ in 0..<4 { finder.move(1) }
        #expect(finder.at == "s")
        finder.widen()
        #expect(finder.long && !finder.here)
        finder.fill([Model("a/llama-4-70b", "Llama 4"), Model("b/qwen-3", "Qwen 3"), Model("a/qwen-3-big", "Qwen 3 Big")], now: "b/qwen-3")
        #expect(finder.at == "b/qwen-3")
        finder.move(1)
        #expect(finder.at == "a/qwen-3-big")
        finder.move(1)
        #expect(finder.at == "a/qwen-3-big")
        finder.text = "QWEN a/"
        #expect(finder.found.map(\.id) == ["a/qwen-3-big"] && finder.at == "a/qwen-3-big")
        finder.text = "gpt"
        #expect(finder.found.isEmpty && finder.at == nil)
        finder.text = ""
        #expect(finder.at == "a/llama-4-70b")
    }

    /// The keys as they arrive in the window, which nobody sees.
    @Test func theArrowsMoveWhileOneTypes() async throws {
        world.models = [Model("a", "Alpha"), Model("b", "Beta"), Model("c", "Gamma")]
        setup.think(with: .openai)
        setup.finder.start(setup.known(.openai), now: Brain.openai.pick)
        setup.finder.widen()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ModelList(setup: setup, finder: setup.finder, brain: .openai))
        window.contentView = host
        window.setContentSize(host.fittingSize)
        #expect(await soon { setup.finder.here })
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let field = try #require(fields(host).first)
        #expect(window.makeFirstResponder(field))
        func press(_ code: UInt16, _ letters: String) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: code)))
        }
        for _ in setup.known(.openai) { try press(125, "\u{F701}") }
        try press(125, "\u{F701}")
        #expect(await soon { setup.finder.at == "b" })
        try press(126, "\u{F700}")
        #expect(await soon { setup.finder.at == "a" })
        try press(36, "\r")
        #expect(await soon { Brain.openai.pick == "a" })
        #expect(!setup.finder.open)
    }

    /// What VoiceOver reads of a view, without a window that anybody sees. It waits until this is in it.
    private func heard(_ words: String, in view: some View) async -> [String] {
        let ask = { (on: Bool) in _ = NSApplication.shared.perform(Selector(("accessibilitySetValue:forAttribute:")), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        ask(true)
        defer { ask(false) }
        let host = NSHostingView(rootView: view.frame(width: 350))
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        func labels(_ part: NSObject) -> [String] {
            func get(_ name: String) -> Any? { part.responds(to: Selector((name))) ? part.value(forKey: name) : nil }
            return [get("accessibilityLabel") as? String].compactMap { $0 } + (get("accessibilityChildren") as? [NSObject] ?? []).flatMap(labels)
        }
        _ = await soon { labels(host).contains { $0.contains(words) } }
        return labels(host)
    }

    /// What a model costs stands beside it before somebody chooses it. Fable can cost extra on top of
    /// the plan, and only its note says so.
    @Test(arguments: Brain.allCases.filter { !$0.models.isEmpty }) func everyModelSaysWhatIsSpecialAboutIt(_ brain: Brain) async throws {
        setup.finder.start(setup.known(brain), now: brain.pick, more: brain != .code)
        let all = await heard(brain.models.last?.name ?? "", in: ModelList(setup: setup, finder: setup.finder, brain: brain))
        for model in brain.models {
            let line = try #require(all.first { $0.hasPrefix(model.name + ".") }, "\(model.name) in \(all)")
            #expect(model.note.isEmpty || line.contains(model.note), "\(line)")
            #expect(line.contains("It can’t see pictures.") == !model.sees, "\(line)")
        }
        guard brain == .code else { return }
        #expect(all.contains { $0.hasPrefix("Fable") && $0.contains("extra on top of your plan") })
        #expect(world.offered.isEmpty && Brain.code.pick == Brain.code.models[0].id)
    }

    /// The list is closed while a slow company still answers, and opened again for another one.
    @Test func aLateListIsNotTakenForAnother() async {
        struct Popover: View {
            let setup: Setup
            var body: some View { if setup.finder.open { ModelList(setup: setup, finder: setup.finder, brain: setup.brain) } }
        }
        world.models = (0..<80).map { Model("m\($0)", "Model \($0)") }
        world.slow = true
        setup.think(with: .openrouter)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Popover(setup: setup))
        setup.finder.start(setup.known(.openrouter), now: Brain.openrouter.pick)
        setup.finder.widen()
        #expect(await soon { world.offered == [.openrouter] })
        setup.finder.open = false
        try? await Task.sleep(for: .milliseconds(50))
        setup.think(with: .groq)
        setup.finder.start(setup.known(.groq), now: Brain.groq.pick)
        await world.go()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(setup.finder.all == setup.known(.groq))
    }

    /// Some companies don't tell whether a model sees pictures. Nobody may read there that it can't.
    @Test func aModelThatNobodyKnowsMayNotSeePictures() async throws {
        let new = Model("new", "New", sees: false)
        for brain in [Brain.groq, .cerebras, .together, .fireworks, .other] { #expect(brain.sight(of: new) == "may not", "\(brain)") }
        for brain in [Brain.openrouter, .mistral, .deepseek, .xai] { #expect(brain.sight(of: new) == "can’t", "\(brain)") }
        #expect(Brain.groq.sight(of: Model("new", "New")) == nil)
        // Fastdive knows these itself.
        let known = try #require(Brain.groq.models.first { !$0.sees })
        #expect(Brain.groq.sight(of: known) == "can’t")

        world.models = [new, known]
        setup.think(with: .groq)
        setup.finder.start(setup.known(.groq), now: Brain.groq.pick)
        setup.finder.widen()
        setup.finder.fill(await setup.offers(of: .groq), now: Brain.groq.pick)
        let all = await heard("New.", in: ModelList(setup: setup, finder: setup.finder, brain: .groq))
        #expect(all.contains("New. new. It may not see pictures."), "\(all)")
        #expect(all.contains { $0.hasPrefix(known.name) && $0.hasSuffix("It can’t see pictures.") }, "\(all)")
        setup.pick(new, for: .groq)
        let words = "It may not see pictures, so"
        let pane = await heard(words, in: BrainPane(dive: dive, setup: setup))
        #expect(pane.contains { $0.contains(words) }, "\(pane)")
    }

    // MARK: An address

    private func test(_ host: String, key: String = "") async {
        setup.look(at: .other)
        (setup.address.host, setup.key) = (host, key)
        setup.tryAddress()
        #expect(await soon { !setup.trying })
    }

    @Test func anAddressIsTestedBeforeItIsUsed() async {
        world.models = [Model("small", "Small", sees: false), Model("eyes", "Eyes")]
        await test("localhost:11434")
        #expect(world.asked == ["http://localhost:11434/v1 "] && setup.news?.contains("2 models") == true)
        #expect(world.kept.isEmpty && Elsewhere.host == nil && dive.brain == .code)
        #expect(setup.address.model == "small" && !setup.address.sees)
        setup.choose(world.models[1])
        setup.useAddress()
        #expect(world.kept == ["http://localhost:11434/v1 eyes true "] && dive.brain == .other)
        #expect(setup.model(of: .other) == world.models[1] && setup.given.contains(.other))
        setup.forgetAddress()
        #expect(Elsewhere.host == nil && !setup.given.contains(.other))
    }

    /// The address and its key go to `Elsewhere.keep` together, and are not saved one by one: a new
    /// address drops the key that was there before.
    @Test func anAddressIsKeptTogetherWithItsKey() async {
        world.models = [Model("small", "Small")]
        await test("https://a.example.com", key: " one ")
        setup.useAddress()
        #expect(world.asked == ["https://a.example.com/v1 one"] && world.kept == ["https://a.example.com/v1 small true one"])
        #expect(world.keys.isEmpty && setup.key.isEmpty && setup.problem == nil && dive.brain == .other)
    }

    @Test func theKeychainCanRefuseTheKeyOfAnAddress() async {
        world.shut = true
        world.models = [Model("small", "Small")]
        await test("https://a.example.com", key: "one")
        setup.useAddress()
        #expect(setup.problem?.contains("keychain") == true && dive.brain == .code)
    }

    @Test func anAddressThatFailsIsNotUsed() async {
        world.wrong[.other] = "Nothing answers there."
        await test("http://localhost:1")
        #expect(setup.problem == "Nothing answers there." && !setup.knowsAddress)
        setup.useAddress()
        #expect(await soon { world.asked.count == 2 && !setup.trying })
        #expect(world.kept.isEmpty && dive.brain == .code)
        // An address that is none is told at once, and nobody is asked.
        await test("http://far.example.com")
        #expect(setup.problem?.contains("https") == true && world.asked.count == 2)
    }

    /// An answer is for the address and the key that were tested, and for no other.
    @Test func aChangeNeedsAnotherTest() async {
        await test("https://a.example.com", key: "one")
        #expect(world.asked == ["https://a.example.com/v1 one"] && setup.knowsAddress)
        setup.key = "two"
        #expect(!setup.knowsAddress)
        setup.tryAddress()
        #expect(await soon { setup.knowsAddress })
        setup.address.host = "https://b.example.com"
        #expect(!setup.knowsAddress && setup.news == nil)
        // It does not tell its models, so somebody has to write one down.
        setup.tryAddress()
        #expect(await soon { setup.knowsAddress })
        setup.useAddress()
        #expect(setup.problem != nil && world.kept.isEmpty)
        setup.address.model = "mine"
        setup.useAddress()
        #expect(world.kept == ["https://b.example.com/v1 mine false two"] && dive.brain == .other)
    }

    @Test func aLateAnswerOfAnAddressCountsForNothing() async {
        world.slow = true
        world.models = [Model("small", "Small")]
        setup.look(at: .other)
        setup.address.host = "localhost:1"
        setup.tryAddress()
        #expect(await soon { world.asked.count == 1 })
        setup.address.host = "localhost:2"
        await world.go()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.address.models == nil && !setup.knowsAddress && setup.news == nil && !setup.trying)
    }

    @Test func whatRunsHereIsOneClickAway() async {
        world.near = [.init(name: "Ollama", address: URL(string: "http://127.0.0.1:11434/v1")!, models: [Model("small", "Small")])]
        setup.look(at: .other)
        #expect(await soon { setup.near.count == 1 })
        setup.take(setup.near[0])
        #expect(setup.knowsAddress && setup.address.model == "small" && world.kept.isEmpty && dive.brain == .code)
        setup.useAddress()
        #expect(world.kept == ["http://127.0.0.1:11434/v1 small true "] && dive.brain == .other)
        setup.look(at: .other)
        #expect(await soon { setup.near.isEmpty })
        // The one that is kept needs no other test.
        #expect(setup.knowsAddress)
    }

    /// It is new on this Mac, or has only models that can't do anything.
    @Test func ollamaWithoutAModelThatWorksSaysSo() async {
        let ollama = Elsewhere.Program(name: "Ollama", address: URL(string: "http://localhost:11434/v1")!, models: [])
        setup.take(ollama)
        #expect(setup.problem?.contains("tools") == true && setup.news == nil && !setup.knowsAddress)
        world.models = [Model("hand:4b", "hand:4b")]
        setup.tryAddress()
        #expect(await soon { setup.knowsAddress } && setup.problem == nil && setup.address.model == "hand:4b")
    }

    /// It takes keys like the window that somebody works in.
    private final class Front: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    /// Tab gets to a company, and Space opens it. The field for its key has the keys then.
    @Test func theKeysOpenACompanyAndPasteAKey() async throws {
        let window = Front(contentRect: NSRect(x: 0, y: 0, width: 560, height: 1100), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrainPane(dive: dive, setup: setup))
        #expect(await soon { setup.state(of: .codex) == .missing })
        func press(_ code: UInt16, _ letters: String) throws {
            let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: code))
            window.sendEvent(key)
        }
        window.makeFirstResponder(window.contentView)
        // What Tab does: the model, Codex, the Claude API, OpenAI. The one in use is no button.
        for _ in 0..<4 {
            let last = window.firstResponder
            window.selectNextKeyView(nil)
            #expect(await soon { window.firstResponder !== last })
        }
        // A view that has the focus just now takes no keys for a moment.
        try await Task.sleep(for: .milliseconds(100))
        try press(49, " ")
        #expect(await soon { setup.looking == .openai })
        #expect(await soon { window.firstResponder is NSText })
        for letter in "sk-proj-1" { try press(0, String(letter)) }
        #expect(await soon { setup.key == "sk-proj-1" })
        #expect(dive.brain == .code)
        try press(36, "\r")
        #expect(await soon { world.keys == [.openai: "sk-proj-1"] })
        #expect(dive.brain == .code && setup.state(of: .openai) == .ready)
    }

    /// A Mac with 13 inches has 900 points from top to bottom, less the menu bar and the Dock.
    @Test(arguments: Brain.allCases) func theSetupWindowFitsOnASmallScreen(_ brain: Brain) {
        if brain.isProgram { setup.think(with: brain) } else { setup.look(at: brain) }
        let host = NSHostingView(rootView: SetupView(dive: dive, setup: setup) {})
        #expect(host.fittingSize.height <= 770, "\(brain.name): \(host.fittingSize.height)")
        setup.look(at: nil)
    }

    // MARK: Programs

    @Test func waitsForAProgramThatComes() async {
        let watch = Task { await setup.watch() }
        defer { watch.cancel() }
        #expect(await soon { setup.state(of: .codex) == .missing })
        // Nobody asked for it, so it does not look all the time.
        let looks = world.looked.count
        try? await Task.sleep(for: .milliseconds(150))
        #expect(world.looked.count == looks)
        setup.install(.codex)
        #expect(await soon(5) { world.looked.count > looks })
        world.programs[.codex] = .signedOut
        #expect(await soon(5) { setup.state(of: .codex) == .signedOut })
        world.programs[.codex] = .ready
        #expect(await soon(5) { setup.state(of: .codex) == .ready })
        #expect(dive.brain == .code)
    }

    /// They close the window and never install it.
    @Test func looksForNoProgramWhenTheWindowIsClosed() async {
        let watch = Task { await setup.watch() }
        defer { watch.cancel() }
        setup.open()
        setup.install(.codex)
        #expect(await soon { world.looked.filter { $0 == .codex }.count > 2 })
        setup.close()
        try? await Task.sleep(for: .milliseconds(150))
        let looks = world.looked.count
        try? await Task.sleep(for: .milliseconds(300))
        #expect(world.looked.count == looks)
    }
}
