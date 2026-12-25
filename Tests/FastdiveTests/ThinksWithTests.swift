import AppKit
@testable import Fastdive
@testable import FastdiveKit
import SwiftUI
import Testing

/// What the person does about what Fastdive thinks with. No company, keychain or program is real.
@MainActor
@Suite(.serialized)
final class ThinksWithTests {
    /// The companies, the keychain and this Mac, and all that they were asked.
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
            ways.has = { [unowned self] in keys[$0] != nil }
            ways.test = { [unowned self] brain, key in
                tested.append("\(brain): \(key)")
                await pause()
                return wrong[brain]
            }
            ways.save = { [unowned self] key, brain in
                if !shut { keys[brain] = key }
                return !shut
            }
            ways.remove = { [unowned self] in keys[$0] = nil }
            ways.offers = { [unowned self] in
                offered.append($0)
                return models
            }
            ways.ask = { [unowned self] url, key in
                asked.append("\(url.absoluteString) \(key)")
                await pause()
                return (models, wrong[.other])
            }
            ways.program = { [unowned self] in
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
    private nonisolated static let names = ["brain", "other.host"] + Brain.allCases.map { "model.\($0.rawValue)" }
    private nonisolated let before = names.map { UserDefaults.standard.object(forKey: $0) as? String }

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
        #expect(setup.looking == .claude && setup.news?.contains("Claude API") == true && dive.brain == .code)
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
        world.models = [Model("gpt-big", "Big", sees: false), Brain.openai.models[0]]
        let all = await setup.offers(of: .openai)
        // The one that works well comes first, and only once.
        #expect(all.map(\.id) == [Brain.openai.models[0].id, "gpt-big"] && world.offered == [.openai])
        setup.pick(all[1], for: .openai)
        #expect(Brain.openai.pick == "gpt-big" && setup.model(of: .openai) == world.models[0])
        setup.pick(all[0], for: .openai)
        #expect(UserDefaults.standard.string(forKey: "model.openai") == nil && setup.model(of: .openai) == all[0])
    }

    @Test func findsAModelWhileOneTypes() {
        let finder = Finder()
        finder.start()
        #expect(finder.all == nil && finder.found.isEmpty)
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
        setup.finder.start()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ModelList(setup: setup, finder: setup.finder, brain: .openai))
        window.contentView = host
        window.setContentSize(host.fittingSize)
        #expect(await soon { setup.finder.found.count == 4 })
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let field = try #require(fields(host).first)
        #expect(window.makeFirstResponder(field))
        func press(_ code: UInt16, _ letters: String) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: code)))
        }
        try press(125, "\u{F701}")
        try press(125, "\u{F701}")
        #expect(await soon { setup.finder.at == "b" })
        try press(126, "\u{F700}")
        #expect(await soon { setup.finder.at == "a" })
        try press(36, "\r")
        #expect(await soon { Brain.openai.pick == "a" })
        #expect(!setup.finder.open)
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
}
