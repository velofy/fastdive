import Foundation
@testable import FastdiveKit
import Testing

/// `codex app-server`, played in the words that the real one used. Every turn is a list of steps.
@MainActor
private final class Played: Session {
    enum Step {
        case say(String), call(String, String), usage(Int)
        /// It fails, and Codex tries again.
        case stumble(String)
        case fail(String, String), wait
    }

    var onLine: ((Data) -> Void)?
    var onClose: ((String) -> Void)?
    var turns: [[Step]]
    private(set) var asked: [(method: String, params: JSON)] = []
    /// What came back to Codex's own questions, by their numbers.
    private(set) var answers: [String: JSON] = [:]
    /// It does not hear that it should stop.
    var stubborn = false
    var settings: JSON = ["mcp_servers": ["files.of mine": ["command": "npx"], "web": ["url": "https://example.com"]]]
    private(set) var starts = 0
    /// What it only answers with an error.
    var unknown = ""
    /// It runs and never says anything.
    var deaf = false
    private var turn = 0
    private var work: Task<Void, Never>?

    init(_ turns: [Step]...) { self.turns = turns }

    func start(arguments: [String], environment: [String: String]) { starts += 1 }
    func stop() { work?.cancel() }

    func tell(_ line: JSON) {
        let data = line.data
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onLine?(data) } }
    }

    func note(_ method: JSON, _ params: JSON) { tell(["method": method, "params": params]) }

    func send(_ line: Data) {
        let line = JSON(line)!, id = line["id"], method = line["method"].string, params = line["params"]
        if deaf { return }
        if method.isEmpty { return answers[String(decoding: id.data, as: UTF8.self)] = line }
        asked.append((method, params))
        switch method {
        case unknown: tell(["id": id, "error": ["code": -32600, "message": "secret detail"]])
        case "config/read": tell(["id": id, "result": ["config": settings]])
        case "thread/start": tell(["id": id, "result": ["thread": ["id": "t1"], "sandbox": ["type": "readOnly"], "approvalPolicy": "never"]])
        case "turn/start":
            turn += 1
            let name = "turn\(turn)"
            tell(["id": id, "result": ["turn": ["id": .text(name)]]])
            let steps = turns.isEmpty ? [.say("Nothing left.")] : turns.removeFirst()
            work = Task { await play(steps, name) }
        case "turn/interrupt":
            tell(["id": id, "result": [:]])
            if stubborn { return }
            work?.cancel()
            note("turn/completed", ["turn": ["id": params["turnId"], "status": "interrupted", "error": .null]])
        case "model/list":
            tell(["id": id, "result": params["cursor"].string.isEmpty
                    ? ["data": [["model": "gpt-6.1-terra", "displayName": "GPT-6.1-Terra", "hidden": false, "inputModalities": ["text", "image"]],
                                ["model": "gpt-secret", "displayName": "Hidden", "hidden": true, "inputModalities": ["text"]]], "nextCursor": "2"]
                    : ["data": [["model": "gpt-7-word", "displayName": "GPT-7-Word", "hidden": false, "inputModalities": ["text"]]], "nextCursor": .null]])
        default: if case .atom = id, id.data != JSON.null.data { tell(["id": id, "result": [:]]) }
        }
    }

    private func play(_ steps: [Step], _ name: String) async {
        var calls = 0
        for step in steps {
            if Task.isCancelled { return }
            switch step {
            case .say(let text):
                note("item/started", ["item": ["type": "agentMessage", "id": "m"]])
                for half in [text.prefix(text.count / 2), text.dropFirst(text.count / 2)] { note("item/agentMessage/delta", ["itemId": "m", "delta": .text(String(half))]) }
                note("item/completed", ["item": ["type": "agentMessage", "id": "m", "text": .text(text)]])
            case .call(let tool, let input):
                calls += 1
                let id = "\(name)-\(calls)", number = 1000 + turn * 10 + calls
                note("item/started", ["item": ["type": "dynamicToolCall", "id": .text(id), "tool": .text(tool)]])
                tell(["id": .init(integerLiteral: number), "method": "item/tool/call", "params": ["callId": .text(id), "tool": .text(tool), "arguments": JSON(Data(input.utf8))!]])
                while answers["\(number)"] == nil { try? await Task.sleep(for: .milliseconds(2)); if Task.isCancelled { return } }
                note("item/completed", ["item": ["type": "dynamicToolCall", "id": .text(id)]])
            case .usage(let count):
                note("thread/tokenUsage/updated", ["tokenUsage": ["last": ["inputTokens": .init(integerLiteral: count)]]])
            case .stumble(let info):
                note("error", ["willRetry": true, "error": ["message": "Reconnecting", "codexErrorInfo": JSON(Data(info.utf8))!]])
            case .fail(let info, let message):
                let error: JSON = ["message": .text(message), "codexErrorInfo": JSON(Data(info.utf8))!]
                note("error", ["willRetry": false, "error": error])
                return note("turn/completed", ["turn": ["id": .text(name), "status": "failed", "error": error]])
            case .wait:
                try? await Task.sleep(for: .seconds(20))
            }
        }
        if !Task.isCancelled { note("turn/completed", ["turn": ["id": .text(name), "status": "completed", "error": .null]]) }
    }

    func params(_ method: String) -> [JSON] { asked.filter { $0.method == method }.map(\.params) }
}

@MainActor
@Suite(.serialized)
struct CodexTests {
    private let click = #"{"steps":[{"do":"click","id":1},{"do":"type","text":"नमस्ते \"you\""}],"say":"The note says hello."}"#

    private func play(_ codex: Played, online: Bool = true) -> Play {
        Play { refused in
            let session = CodexSession(path: "", model: "gpt-6.1-terra", refused: refused, played: codex)
            session.online = { online }
            return session
        }
    }

    @Test func aQuestionIsAnswered() async throws {
        let codex = Played([.say("It is नौ o’clock."), .usage(900)], [.say("Still nine."), .usage(950)])
        let play = play(codex)
        let done = await play.finish("what time is it")
        #expect(done?.ok == true && done?.text == "It is नौ o’clock." && play.results.count == 1)

        // The thread has the engine's prompt and tools, is kept nowhere, and can do nothing else.
        let thread = codex.params("thread/start")[0]
        let args = play.commands.first { $0.do == "spawn" }!.args!
        #expect(thread["baseInstructions"].string == args[args.firstIndex(of: "--system-prompt")! + 1])
        #expect(thread["ephemeral"].bool == true && thread["sandbox"].string == "read-only" && thread["approvalPolicy"].string == "never")
        #expect(thread["model"].string == "gpt-6.1-terra" && String(decoding: thread["environments"].data, as: UTF8.self) == "[]")
        #expect(String(decoding: thread["config"].data, as: UTF8.self) == #"{"mcp_servers":{"files.of mine":{"enabled":false},"web":{"enabled":false}}}"#)
        let listed = play.down.compactMap { line in line["response"]["response"]["mcp_response"]["result"]["tools"].items }.first { !$0.isEmpty }!
        #expect(thread["dynamicTools"].items.map { $0["name"].string } == listed.map { $0["name"].string } && !listed.isEmpty)
        for (sent, own) in zip(thread["dynamicTools"].items, listed) { #expect(sent["inputSchema"].data == own["inputSchema"].data) }

        // The screen went along, inside the line.
        let input = codex.params("turn/start")[0]["input"].items
        #expect(input.contains { $0["type"].string == "image" && $0["url"].string.hasSuffix(";base64,\(Data("picture 1".utf8).base64EncodedString())") })
        #expect(input.contains { $0["text"].string.contains("what time is it") })
        // The same thread goes on, and the engine knows how long it is.
        #expect(await play.finish("and now")?.text == "Still nine." && codex.params("thread/start").count == 1)
        #expect(play.up.filter { $0["event"]["type"].string == "message_start" }.map { $0["event"]["message"]["usage"]["input_tokens"].int } == [0, 900])
    }

    @Test func aCallGetsItsResultAndTheNewScreen() async throws {
        let codex = Played([.say("I look."), .call("look", "{}"), .usage(900), .say("Both are done."), .usage(1000)])
        let play = play(codex)
        #expect(await play.finish("look at it")?.text == "Both are done.")
        let answer = codex.answers["1011"]!["result"]
        #expect(answer["success"].bool == true && answer["contentItems"].items.contains { $0["type"].string == "inputText" })
        #expect(answer["contentItems"].items.contains { $0["imageUrl"].string.hasPrefix("data:image/") })
        // The engine knows of the end of the answer before the tool runs.
        let up = play.up.map { $0["event"]["type"].string + $0["request"]["message"]["method"].string }.filter { ["message_start", "message_stop", "tools/call"].contains($0) }
        #expect(up == ["message_start", "message_stop", "tools/call", "message_start", "message_stop"] && codex.params("turn/interrupt").isEmpty)
    }

    /// A window that shows that a step has worked. The engine sees it, and wants no more words.
    @Test func aTurnEndsWhenNothingMoreIsNeeded() async throws {
        let codex = Played([.call("act", #"{"steps":[{"do":"open_app","text":"Notes"}],"say":"Here are your notes."}"#), .usage(900), .wait], [.say("Good."), .usage(950)])
        let play = play(codex)
        let done = await play.finish("show me what I wrote down")
        #expect(done?.ok == true && done?.text == "Here are your notes." && play.times("step") == 1)
        // Codex had the result before it was stopped, so it knows of it.
        #expect(codex.answers["1011"]?["result"]["success"].bool == true)
        #expect(await play.until { codex.params("turn/interrupt").first?["turnId"].string == "turn1" })
        #expect(await play.finish("thanks")?.text == "Good." && play.results.count == 2 && play.results.allSatisfy { $0["is_error"].bool == false })
    }

    @Test func anInterruptGivesOneResult() async throws {
        let codex = Played([.wait], [.say("Well, "), .wait], [.call("act", click), .usage(900), .wait], [.say("Fine."), .usage(950)])
        let play = play(codex)
        play.ask("one")
        #expect(await play.until { codex.params("turn/start").count == 1 })
        play.engine.event("stop")
        play.ask("two")
        #expect(await play.until { play.up.contains { $0["event"]["delta"]["type"].string == "text_delta" } })
        play.engine.event("stop")
        // While the session waits for a step.
        play.slow = true
        play.ask("three")
        #expect(await play.until { play.times("step") == 1 })
        play.ask("four")
        play.slow = false
        #expect(await play.until { play.done?.text == "Fine." })
        #expect(play.results.map { $0["is_error"].bool } == [true, true, true, false] && play.closed.isEmpty)
        // No turn began before the one before it had ended.
        let order = codex.asked.map(\.method).filter { $0.hasPrefix("turn/") }
        #expect(order == ["turn/start", "turn/interrupt", "turn/start", "turn/interrupt", "turn/start", "turn/interrupt", "turn/start"])
    }

    @Test func aRequestBeforeTheThreadWaits() async throws {
        let codex = Played([.say("Here."), .usage(900)])
        let session = CodexSession(path: "", model: "m", refused: {}, played: codex)
        var up: [JSON] = []
        session.onLine = { up.append(JSON($0)!) }
        func user(_ text: String) { session.send(JSON.object([("type", "user"), ("message", ["content": [["type": "text", "text": .text(text)]]])]).data) }
        func until(_ what: () -> Bool) async -> Bool { for _ in 0..<600 { if what() { return true }; try? await Task.sleep(for: .milliseconds(5)) }; return false }
        session.start(arguments: ["--system-prompt", "Be kind."], environment: [:])
        user("one")
        user("two")
        // The first is stopped before Codex ever heard of it.
        session.send(Data(#"{"type":"control_request","request_id":"s","request":{"subtype":"interrupt"}}"#.utf8))
        session.send(Data(#"{"type":"control_request","request_id":"start","request":{"subtype":"initialize"}}"#.utf8))
        #expect(await until { up.contains { $0["request"]["message"]["method"].string == "tools/list" } })
        session.send(Data(#"{"type":"control_request","request_id":"s2","request":{"subtype":"interrupt"}}"#.utf8))
        user("three")
        #expect(codex.params("thread/start").isEmpty)
        let id = up.last { $0["type"].string == "control_request" }!["request_id"]
        session.send(JSON.object([("type", "control_response"), ("response", ["request_id": id, "response": ["mcp_response": ["result": ["tools": []]]]])]).data)
        #expect(await until { up.filter { $0["type"].string == "result" }.count == 3 })
        #expect(codex.params("turn/start").map { $0["input"].items[0]["text"].string } == ["three"] && codex.params("turn/interrupt").isEmpty)
        session.stop()
    }

    @Test func whatGoesWrongIsSaidInPlainWords() async throws {
        let codex = Played(
            [.fail(#""usageLimitExceeded""#, "secret detail")], [.fail(#""other""#, "The 'x' model is not supported when using Codex with a ChatGPT account.")],
            [.fail(#""serverOverloaded""#, "secret detail")], [.stumble(#"{"responseStreamDisconnected":{"httpStatusCode":null}}"#), .say("Better."), .usage(9)],
            [.say("Half"), .stumble(#"{"responseStreamDisconnected":{"httpStatusCode":null}}"#), .wait],
            [.stumble(#"{"responseStreamDisconnected":{"httpStatusCode":500}}"#), .stumble(#"{"responseStreamDisconnected":{"httpStatusCode":500}}"#), .stumble(#"{"responseStreamDisconnected":{"httpStatusCode":500}}"#), .wait],
            [.fail(#""unauthorized""#, "secret detail")], [.say("Back."), .usage(9)])
        let play = play(codex)
        let words = ["You have used all that your ChatGPT plan gives for now.", "Your ChatGPT plan does not have this model. Please choose another one.",
                     "Codex has too much to do right now. Please ask again.", "Better.", "The connection to Codex broke. Please ask again.",
                     "Codex has too much to do right now. Please ask again.", "Codex is not signed in any more. Please sign in again.", "Back."]
        for (i, words) in words.enumerated() {
            #expect(play.refused == (i < 7 ? 0 : 1))
            let done = await play.finish("ask \(i)")
            #expect(done?.text == words && done?.ok == (i == 3 || i == 7))
        }
        #expect(!play.up.contains { String(decoding: $0.data, as: UTF8.self).contains("secret detail") } && play.closed.isEmpty)
    }

    @Test func withoutANetworkNobodyWaits() async throws {
        let codex = Played([.stumble(#"{"responseStreamDisconnected":{"httpStatusCode":null}}"#), .wait])
        #expect(await play(codex, online: false).finish("hello")?.text == "There is no internet connection.")
        #expect(codex.params("turn/interrupt").count == 1)
    }

    @Test func aPlanTellsWhenItGivesMore() {
        let now = Date()
        func limits(_ first: (Int, Double), _ second: (Int, Double)) -> JSON {
            func window(_ w: (Int, Double)) -> JSON { ["usedPercent": .init(integerLiteral: w.0), "resetsAt": .init(integerLiteral: Int(now.timeIntervalSince1970 + w.1))] }
            return ["primary": window(first), "secondary": window(second)]
        }
        #expect(CodexSession.back(.null) == nil && CodexSession.back(limits((40, 60), (99, 60))) == nil && CodexSession.back(limits((100, -60), (0, 60))) == nil)
        #expect(CodexSession.back(limits((100, 60), (100, 3 * 86400)))!.hasPrefix("on \(now.addingTimeInterval(3 * 86400).formatted(.dateTime.weekday(.wide))) at "))
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(43200)
        #expect(CodexSession.back(["primary": ["usedPercent": 100, "resetsAt": .init(integerLiteral: Int(noon.timeIntervalSince1970) + 3600)]], now: noon)!.hasPrefix("at "))
    }

    /// All of these are off. If one is asked for anyway, the answer is no.
    @Test func nothingElseIsAllowed() async throws {
        let codex = Played([.wait])
        let play = play(codex)
        play.ask("hello")
        #expect(await play.until { codex.params("turn/start").count == 1 })
        let no = [("item/commandExecution/requestApproval", #"{"decision":"decline"}"#), ("item/fileChange/requestApproval", #"{"decision":"decline"}"#),
                  ("item/permissions/requestApproval", #"{"permissions":{}}"#), ("mcpServer/elicitation/request", #"{"action":"decline"}"#),
                  ("item/tool/requestUserInput", #"{"answers":{}}"#), ("execCommandApproval", ""), ("account/chatgptAuthTokens/refresh", "")]
        for (i, (method, _)) in no.enumerated() { codex.tell(["id": .init(integerLiteral: i), "method": .text(method), "params": [:]]) }
        #expect(await play.until { codex.answers.count == no.count })
        for (i, (_, answer)) in no.enumerated() {
            let got = codex.answers["\(i)"]!
            #expect(answer.isEmpty ? got["error"]["code"].int == -32601 : String(decoding: got["result"].data, as: UTF8.self) == answer)
        }
        // One that runs a command all the same is stopped at once, and the person hears of it.
        codex.note("item/started", ["item": ["type": "commandExecution", "id": "c"]])
        #expect(await play.until { play.closed == ["Codex wanted to do something that Fastdive does not allow."] })
        #expect(play.results.first?["result"].string == play.closed[0])
    }

    @Test func oneThatEndsOrHangsIsTold() async throws {
        let codex = Played([.wait], [.wait], [.say("Again."), .usage(9)])
        let play = play(codex)
        play.ask("one")
        #expect(await play.until { codex.params("turn/start").count == 1 })
        codex.onClose?("ERROR something of its own")
        #expect(await play.until { play.closed == ["Codex stopped by itself. Please ask again."] })
        // The engine starts another one.
        #expect(await play.until { codex.starts == 2 && codex.params("thread/start").count == 2 })
        codex.stubborn = true
        play.ask("two")
        #expect(await play.until { codex.params("turn/start").count == 2 })
        play.engine.event("stop")
        for _ in 0..<120 where play.closed.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(play.closed.last == "Codex did not stop. Please ask again.")
    }

    /// Codex was removed, is broken, or is too old: it is tried a few times and not for ever.
    @Test func oneThatNeverWorksIsLeftAlone() async throws {
        let old = Played()
        old.unknown = "thread/start"
        let gone = Play { CodexSession(path: "/nowhere/codex", model: "gpt-6.1-terra", refused: $0) }
        let silent = Played()
        silent.deaf = true
        let hangs = Play {
            let session = CodexSession(path: "", model: "gpt-6.1-terra", refused: $0, played: silent)
            session.patience = 0.2
            return session
        }
        for play in [play(old), gone, hangs] {
            #expect(await play.until { play.times("offline") == 1 })
            try await Task.sleep(for: .milliseconds(100))
            #expect(play.times("spawn") == 3 && play.times("ready") == 0 && play.times("offline") == 1)
        }
        // Up is only what can answer.
        let good = play(Played())
        #expect(await good.until { good.times("ready") == 1 } && good.times("spawn") == 1)
    }

    @Test func aTalkThatIsTooLongStartsOver() async throws {
        let codex = Played([.fail(#""contextWindowExceeded""#, "secret detail")], [.say("New."), .usage(9)])
        let play = play(codex)
        play.ask("one")
        #expect(await play.until { play.closed == ["This talk got too long for Codex. Please ask again."] && codex.params("thread/start").count == 2 })
        #expect(await play.finish("two")?.text == "New.")
    }

    /// The program itself still counts a sign-in that OpenAI does not take any more.
    @Test func aLostSignInCountsUntilThereIsANewOne() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "codex-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(!Codex.lost(home: home.path))
        let file = home.appending(path: "auth.json")
        try Data("{}".utf8).write(to: file)
        Codex.lose(home: home.path)
        #expect(Codex.lost(home: home.path))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
        #expect(!Codex.lost(home: home.path))
        try FileManager.default.removeItem(at: file)
        Codex.lose(home: home.path)
        #expect(!Codex.lost(home: home.path))
    }

    // MARK: The program

    @Test func theModelsAreAskedFor() async {
        let codex = Played()
        #expect(await Codex.offers(of: AppServer(played: codex)) == [Model("gpt-6.1-terra", "GPT-6.1 Terra"), Model("gpt-7-word", "GPT-7 Word", sees: false)])
        #expect(Codex.models.first?.id == "gpt-6.1-terra" && Codex.models.allSatisfy(\.sees))
        #expect(await Codex.offers("/nowhere/codex").isEmpty)
    }

    @Test func anOldOneIsKnown() {
        for good in ["codex-cli 0.177.4\n", "codex-cli 0.178.0-alpha.3", "codex-cli 1.0.0"] { #expect(Codex.fits(good)) }
        for bad in ["codex-cli 0.176.9", "codex-cli 0.99.0", "", "command not found", "codex-cli 0.177", "-"] { #expect(!Codex.fits(bad)) }
    }

    /// Whole runs with a small program that plays Codex, so that macOS really holds it.
    @Test func itIsLockedInAndLeavesNothing() async throws {
        let files = FileManager.default
        // Signs that mean something in the rules of macOS don't open them.
        let all = files.temporaryDirectory.appending(path: "codex-test \"é\" (it's) [a+b] \\ $x.*-\(UUID().uuidString)")
        let (package, home) = (all.appending(path: "codex"), all.appending(path: "home"))
        let inside = all.appending(path: "codex-darwin-arm64/vendor/aarch64-apple-darwin/bin")
        defer { try? files.removeItem(at: all) }
        for folder in [package.appending(path: "bin"), home, inside] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        // As npm has it: a script, and the program in the package next to it.
        let script = package.appending(path: "bin/codex.js"), program = inside.appending(path: "codex")
        try "#!/usr/bin/env node\n".write(to: script, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        #expect(Codex.program(script.path) == nil)
        try "Say banana.".write(to: home.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
        try Self.source.write(to: all.appending(path: "codex.c"), atomically: true, encoding: .utf8)
        #expect(ClaudeCode.run("/usr/bin/cc", ["-framework", "CoreFoundation", "-o", program.path, all.appending(path: "codex.c").path], timeout: 60).status == 0)
        let real = try #require(Codex.program(script.path))
        #expect(real.hasSuffix("/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"))

        let place = String((real as NSString).deletingLastPathComponent.dropLast("/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin".count))
        let state = "\(place)/state"
        try files.createDirectory(atPath: state, withIntermediateDirectories: true)
        let line = Codex.locked(real, home: "\(place)/home", state: state)
        let told = ClaudeCode.run(line[0], line.dropFirst() + ["try", "\(place)/home", state], timeout: 10).out
        #expect(told == "start no\nread no\nwrite home no\nwrite else no\nwrite sign-in yes\nwrite own yes\n")
        // Nothing that macOS would do for it outside the lock.
        let other = Process(), planted = "co.velofy.fastdive-test-\(UUID().uuidString)"
        (other.executableURL, other.arguments, other.environment) = (URL(filePath: real), ["wait"], ["SECRET": "PLANTED"])
        try other.run()
        defer { other.terminate(); ClaudeCode.run("/usr/bin/defaults", ["delete", planted], timeout: 5) }
        let around = ["around", planted, "\(other.processIdentifier)"]
        func settings() -> Bool { ClaudeCode.run("/usr/bin/defaults", ["read", planted, "a"], timeout: 5).status == 0 }
        #expect(ClaudeCode.run(real, around + ["\(place)/home", state], timeout: 10).out == "helpers yes\nothers yes\nmove yes\ncaches yes\n" && settings())
        try files.removeItem(atPath: "\(place)/home/rules")
        ClaudeCode.run("/usr/bin/defaults", ["delete", planted], timeout: 5)
        let shut = "helpers no\nothers no\nmove no\ncaches no\n"
        #expect(ClaudeCode.run(line[0], line.dropFirst() + around + ["\(place)/home", state], timeout: 10).out == shut && !settings())

        // A whole talk through the pipes.
        func rooms() -> [String] { (try? files.contentsOfDirectory(atPath: Codex.Room.all.path)) ?? [] }
        try files.createDirectory(at: Codex.Room.all.appending(path: "999999-old"), withIntermediateDirectories: true)
        let play = Play { CodexSession(path: script.path, model: "gpt-test", refused: $0) }
        #expect(await play.until { rooms().contains { $0.hasPrefix("\(getpid())-") } && !rooms().contains("999999-old") })
        #expect(await play.finish("hello")?.text == "locked, with a room and gpt-test")
        play.session.stop()
        #expect(await play.until { !rooms().contains { $0.hasPrefix("\(getpid())-") } })

        // A job starts with a new Codex too. But without a limit for the web it does not.
        let signedIn = URL(filePath: "\(place)/home"), box = Box(program: URL(filePath: real), home: signedIn)
        defer { box.close() }
        let start = try box.open(prompt: "p", task: "t")
        // The same in the box, up to the name of the program.
        let inBox = start.prefix(through: try #require(start.firstIndex(of: real))) + around + ["\(place)/home", box.room.path]
        #expect(ClaudeCode.run("/bin/sh", Array(inBox), timeout: 10).out == shut && !settings())
        #expect(!start.contains { $0.hasPrefix("features.goals=") || $0.hasPrefix("notify=") } && start.contains("web_search=\"indexed\"") && start.contains("features.shell_tool=false"))
        #expect(Box.obstacle(script.path, home: signedIn) == nil)
        try Data().write(to: URL(filePath: "\(real)-has-no-search"))
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: real)
        #expect(Box.obstacle(script.path, home: signedIn)?.contains("newer than Fastdive knows") == true)
    }

    private static let source = #"""
    #include <CoreFoundation/CoreFoundation.h>
    #include <fcntl.h>
    #include <signal.h>
    #include <spawn.h>
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <sys/stat.h>
    #include <sys/sysctl.h>
    #include <sys/wait.h>
    #include <unistd.h>

    static void tells(const char *what, int yes) { printf("%s %s\n", what, yes ? "yes" : "no"); }
    static int writes(const char *folder, const char *name) {
        char path[4096];
        snprintf(path, sizeof path, "%s/%s", folder, name);
        return open(path, O_CREAT | O_WRONLY, 0600) >= 0;
    }

    /// 0 when macOS lets this program do it.
    extern int sandbox_check(pid_t, const char *, int, ...);

    static int others(int pid) {
        int what[] = {CTL_KERN, KERN_PROCARGS2, pid};
        size_t size = 1 << 20;
        char *all = calloc(1, size);
        return kill(pid, 0) == 0 || (sysctl(what, 3, all, &size, 0, 0) == 0 && memmem(all, size, "PLANTED", 7));
    }

    int main(int n, char **with) {
        char path[4096], *line = 0;
        size_t room = 0;
        setvbuf(stdout, 0, _IOLBF, 0);
        if (!strcmp(with[1], "try")) {
            char *none[] = {"true", 0};
            pid_t child;
            tells("start", posix_spawn(&child, "/usr/bin/true", 0, 0, none, 0) == 0);
            snprintf(path, sizeof path, "%s/AGENTS.md", with[2]);
            tells("read", open(path, O_RDONLY) >= 0);
            tells("write home", writes(with[2], "config.toml"));
            tells("write else", writes("/private/tmp", "codex-test-file"));
            tells("write sign-in", writes(with[2], ".auth-new") && writes(with[2], "auth.json"));
            tells("write own", writes(with[3], "log"));
            return 0;
        }
        if (!strcmp(with[1], "wait")) return sleep(20);
        if (!strcmp(with[1], "around")) {
            CFStringRef app = CFStringCreateWithCString(0, with[2], kCFStringEncodingUTF8);
            const int name = 2;
            tells("helpers", !sandbox_check(getpid(), "lsopen", 0) || !sandbox_check(getpid(), "mach-lookup", name, "com.apple.pasteboard.1") || !sandbox_check(getpid(), "mach-lookup", name, "com.apple.windowserver.active"));
            CFPreferencesSetAppValue(CFSTR("a"), CFSTR("b"), app);
            CFPreferencesAppSynchronize(app);
            tells("others", others(atoi(with[3])));
            char from[4096];
            snprintf(from, sizeof from, "%s/rules", with[5]);
            snprintf(path, sizeof path, "%s/rules", with[4]);
            mkdir(from, 0700);
            tells("move", rename(from, path) == 0);
            snprintf(path, sizeof path, "/Library/Caches/%s", with[2]);
            tells("caches", open(path, O_CREAT | O_WRONLY, 0600) >= 0);
            unlink(path);
            return 0;
        }
        if (!strcmp(with[1], "debug")) { puts("{\"models\":[{\"slug\":\"gpt-other\",\"tool_mode\":\"code_mode_only\"}]}"); return 0; }
        // As since 0.180: it does not start with a setting that it does not know, and tells of one at a time.
        snprintf(path, sizeof path, "%s-has-no-search", with[0]);
        const char *all[] = {"features.goals", "notify", "web_search"};
        int count = access(path, F_OK) ? 2 : 3;
        for (int i = 1; i < n; i++) for (int k = 0; k < count; k++) {
            const char *gone = all[k];
            if (!strncmp(with[i], gone, strlen(gone)) && with[i][strlen(gone)] == '=') { fprintf(stderr, "Error: unknown configuration field `%s` for -c/--config.\n", gone); return 1; }
        }
        if (!strcmp(with[1], "features")) return 0;
        // Its own list of models is among the settings, and has the model with none of Codex's tools.
        char models[4096] = "";
        for (int i = 1; i < n; i++) if (!strncmp(with[i], "model_catalog_json=\"", 20)) {
            FILE *file = fopen(strtok(strdup(with[i] + 20), "\""), "r");
            if (file) { fgets(models, sizeof models, file); fclose(file); }
        }
        const char *model = strstr(models, "\"slug\":\"gpt-test\",\"tool_mode\":\"direct\"") ? "gpt-test" : "no model";
        while (getline(&line, &room, stdin) > 0) {
            char *id = strstr(line, "\"id\":");
            int number = id ? atoi(id + 5) : 0;
            if (strstr(line, "\"config/read\"")) printf("{\"id\":%d,\"result\":{\"config\":{}}}\n", number);
            else if (strstr(line, "\"thread/start\"")) printf("{\"id\":%d,\"result\":{\"thread\":{\"id\":\"t\"},\"sandbox\":{\"type\":\"readOnly\"},\"approvalPolicy\":\"never\"}}\n", number);
            else if (strstr(line, "\"turn/start\"")) {
                char *here = getcwd(path, sizeof path);
                printf("{\"id\":%d,\"result\":{\"turn\":{\"id\":\"u\"}}}\n", number);
                printf("{\"method\":\"item/agentMessage/delta\",\"params\":{\"delta\":\"locked, with %s and %s\"}}\n", here && strstr(here, "/fastdive-codex/") ? "a room" : "nothing", model);
                printf("{\"method\":\"turn/completed\",\"params\":{\"turn\":{\"id\":\"u\",\"status\":\"completed\"}}}\n");
            } else if (id) printf("{\"id\":%d,\"result\":{}}\n", number);
        }
        return 0;
    }
    """#
}
