import Foundation
@testable import FastdiveKit
import Testing

/// How the companies with Chat Completions differ from each other. What they have in common is in
/// `SessionTests`.
@MainActor
@Suite(.serialized)
struct ChatTests {
    private nonisolated static let brains: [Brain] = [.deepseek, .together, .openrouter, .groq, .mistral, .xai, .fireworks, .cerebras]
    private let side = Side.chat
    private let click = (name: "act", input: #"{"steps":[{"do":"click","id":1}]}"#)

    private func chat(_ brain: Brain, _ mock: Mock, model: String? = nil, change: (inout Company) -> Void = { _ in }) -> Chat {
        var company = brain.company!
        company.host = mock.url
        change(&company)
        return Chat(company, model: model ?? company.models[0].id)
    }

    private func pieces(_ all: String...) -> [Mock.Step] { [.head(200)] + all.map { .send(side.sse($0)) } }
    private func pictures(_ json: JSON) -> Int { String(decoding: json.data, as: UTF8.self).components(separatedBy: #""image_url":{"#).count - 1 }

    // MARK: The table

    @Test(arguments: brains)
    func everyCompanyIsComplete(_ brain: Brain) {
        let company = brain.company!
        #expect(company.host.scheme == "https" && company.page?.scheme == "https" && company.path.hasSuffix("chat/completions"))
        #expect((2...5).contains(company.models.count) && Set(company.models.map(\.id)).count == company.models.count)
        // The usual one sees, and each that is offered knows how to be quick.
        #expect(company.models[0].sees && company.models.allSatisfy { company.calm[$0.id] ?? company.calm[""] != nil })
        #expect(company.calm.keys.allSatisfy { id in id.isEmpty || company.models.contains { $0.id == id } })
        #expect(brain.models == company.models && brain.name == company.name && brain.page == company.page)
        #expect(brain.goes.contains("go to \(company.name)") && brain.goes.hasSuffix(".") && !brain.goes.contains("—"))
        #expect(brain.goes.contains("China") == (brain == .deepseek))
    }

    /// Only certain signs count, and no two companies share one.
    @Test func aKeyGoesToItsOwnCompanyOnly() async {
        for (key, brain) in [("gsk_abc", Brain.groq), ("sk-or-v1-abc", .openrouter), ("sk-ant-abc", .claude), ("xai-abc", .xai)] {
            for other in Self.brains + [.openai, .gemini, .claude] where other != brain {
                #expect(await other.test(key) == "This is a key for \(brain.name), so it only goes there.", "\(other)")
            }
        }
        #expect(await Brain.deepseek.test("") == "DeepSeek does not accept this key.")
        #expect(await Brain.mistral.test("a b") == "Mistral does not accept this key.")
    }

    // MARK: Requests

    @Test(arguments: brains)
    func everyCompanyGetsWhatItWants(_ brain: Brain) async throws {
        let mock = try await Mock(side.says(calls: [click, ("look", "{}")]), side.says("Done with both."), side.says("Bye."))
        let chat = chat(brain, mock), company = chat.company
        let play = Play(chat)
        #expect(await play.finish("click and look")?.text == "Done with both.")
        #expect(await play.finish("bye")?.text == "Bye.")
        let (first, second, third) = (mock.requests[0].body, mock.requests[1].body, mock.requests[2].body)
        #expect(mock.requests.allSatisfy { $0.line == "POST /\(company.path) HTTP/1.1" && $0.headers["authorization"] == "Bearer \(secret)" })
        #expect(first["model"].string == company.models[0].id && first["stream"].bool == true)
        // Its own name for the length of an answer, and not the other one.
        let names = ["max_tokens", "max_completion_tokens"]
        #expect(names.filter { first[$0].int != nil } == [company.most.name])
        for more in [company.more, company.calm[company.models[0].id] ?? company.calm[""]!] {
            guard case .object(let all) = more else { continue }
            for (name, value) in all { #expect(first[name].data == value.data, "\(name)") }
        }
        // Some know a talk by its name, which is the same all the time.
        #expect(first["prompt_cache_key"].string.isEmpty != company.keepsTalk && first["prompt_cache_key"].data == third["prompt_cache_key"].data)

        // The results stand together, right after the calls. A picture is in them, or comes behind them.
        let sent = second["messages"].items
        let roles = sent.map { $0["role"].string }
        #expect(roles == ["system", "user", "assistant", "tool", "tool"] + (company.showsResults ? [] : ["user"]))
        #expect(sent[2]["tool_calls"].items.map { $0["id"].string } == ["toolu_2", "toolu_3"] && sent[3]["tool_call_id"].string == "toolu_2" && sent[4]["tool_call_id"].string == "toolu_3")
        #expect(pictures(second) == min(3, company.pictures) && sent[3...4].allSatisfy { pictures($0) == (company.showsResults ? 1 : 0) })
        if !company.showsResults {
            #expect(sent[3]["content"].string.hasPrefix("Done.") && !sent[4]["content"].string.isEmpty)
            #expect(sent[5]["content"].items.map { $0["type"].string } == ["text", "image_url", "text", "image_url"])
            #expect(sent[5]["content"].items[0]["text"].string.contains("act") && sent[5]["content"].items[2]["text"].string.contains("look"))
        }
        // Thinking goes back only where it has to, and most forget it when the request is over.
        #expect(sent[2]["reasoning_content"].string == (company.thinking == .never ? "" : "EqQB+/=="))
        #expect(third["messages"].items[2]["reasoning_content"].string == (company.thinking == .always ? "EqQB+/==" : ""))
        #expect(third["messages"].items.map { $0["role"].string } == ["system", "user", "assistant", "tool", "tool", "assistant", "user"] && pictures(third) == 1)
    }

    @Test func aModelWithoutEyesIsToldSo() async throws {
        let mock = try await Mock(side.says(calls: [click]), side.says("Clicked."))
        let chat = chat(.groq, mock, model: "openai/gpt-oss-120b")
        #expect(!chat.sees)
        let play = Play(chat)
        #expect(await play.finish("click it")?.text == "Clicked.")
        for request in mock.requests {
            let text = String(decoding: request.body.data, as: UTF8.self)
            #expect(!text.contains("image_url") && !text.contains("cGlj"))
            // Without pictures everything is a plain string, which all of them take.
            #expect(request.body["messages"].items.allSatisfy { $0["content"].items.isEmpty })
            let system = request.body["messages"].items[0]["content"].string
            #expect(system.contains("You can't see pictures.") && system.contains("scribble") && system.contains("never give x and y") && !system.contains("pixels of the picture"))
            #expect(request.body["messages"].items[1]["content"].string.contains("New Note"))
        }
        // One that nobody knows gets no picture either, until somebody says that it sees.
        #expect(!Chat(.groq, model: "new").sees && Chat(.groq, model: "new", sees: true).sees)
        let system = Chat(.groq, model: "new", sees: true).body(system: "Hello.", tools: [], turns: [])["messages"].items[0]["content"].string
        #expect(system.hasPrefix("Hello.") && system.contains("pixels of the picture") && !system.contains("can't see"))
    }

    /// Claude reads the same again for less only when asked, also through OpenRouter.
    @Test func onlyClaudeIsAskedToKeepWhatItRead() {
        func asks(_ company: Company, _ model: String) -> Bool { Chat(company, model: model).body(system: "", tools: [], turns: [])["cache_control"]["type"].string == "ephemeral" }
        #expect(asks(.openrouter, "anthropic/claude-sonnet-5.6") && asks(.openrouter, "anthropic/new") && !asks(.openrouter, "openai/gpt-6.1-terra") && !asks(.together, "anthropic/new"))
    }

    /// A company takes only so many pictures. The newest are what counts.
    @Test func onlyTheNewestPicturesGo() async throws {
        let mock = try await Mock()
        for _ in 0..<5 { mock.add(side.says(calls: [click])) }
        mock.add(side.says("There."))
        let play = Play(chat(.groq, mock))
        #expect(await play.finish("click a lot")?.text == "There.")
        #expect(mock.requests.map { pictures($0.body) } == [1, 2, 3, 3, 3, 3])
        let last = String(decoding: mock.requests[5].body.data, as: UTF8.self)
        for i in 1...6 { #expect(last.contains(Data("picture \(i)".utf8).base64EncodedString()) == (i > 3), "\(i)") }
        #expect(last.components(separatedBy: "A newer one follows.").count == 4)

        // Where there is more room, several go at once, so that the rest can be read from the cache.
        let turn = Turn(asked: [.text("Look.")] + (0..<23).map { .picture(type: "image/jpeg", data: .text("p\($0)")) })
        #expect(pictures(Chat(.deepseek, model: "deepseek-flash").body(system: "", tools: [], turns: [turn])) == 13)
    }

    // MARK: Answers

    /// xAI writes a call in one piece, and others leave out its place, its id or the string around its arguments.
    @Test(arguments: [
        #"{"index":0,"id":"a","type":"function","function":{"name":"act","arguments":"{\"steps\":[{\"do\":\"click\",\"id\":1}]}"}}"#,
        #"{"id":"a","function":{"name":"act","arguments":"{\"steps\":[{\"do\":\"click\",\"id\":1}]}"}}"#,
        #"{"function":{"name":"act","arguments":{"steps":[{"do":"click","id":1}]}}}"#,
    ])
    func aCallMayComeWhole(_ call: String) async throws {
        // The reason comes in the same piece, or in the next.
        for why in ["tool_calls", "stop", nil] {
            let mock = try await Mock(pieces(side.piece(#"{"role":"assistant","content":null,"tool_calls":[\#(call)]}"#, why)) + (why == nil ? [side.ends] : []), side.says("Clicked."))
            let play = Play(chat(.xai, mock))
            #expect(await play.finish("click")?.text == "Clicked." && play.times("step") == 1)
            let sent = mock.requests[1].body["messages"].items
            #expect(!sent[2]["tool_calls"].items[0]["id"].string.isEmpty && sent[2]["tool_calls"].items[0]["id"].string == sent[3]["tool_call_id"].string)
            #expect(sent[2]["tool_calls"].items[0]["function"]["arguments"].string == click.input && sent[2]["content"].data == JSON.null.data)
        }
    }

    @Test func severalCallsMayBeMixed() async throws {
        let halves = (side.grows(String(click.input.prefix(20)), at: 0), side.grows(String(click.input.dropFirst(20)), at: 0))
        let mixed = side.opens("act", at: 0) + halves.0 + side.opens("look", at: 1) + halves.1 + side.grows("{}", at: 1)
        // The same place for all calls: only a new id tells that it is another one.
        let same = #"{"tool_calls":[{"index":0,"id":"a","function":{"name":"act","arguments":"{\"steps\":[{\"do\":\"click\",\"id\":1}]}"}}]}"#
        let next = #"{"tool_calls":[{"index":0,"id":"b","function":{"name":"look","arguments":"{}"}}]}"#
        // Id and name come with every piece.
        let again = #"{"tool_calls":[{"index":0,"id":"a","function":{"name":"act","arguments":"{\"steps\":[{\"do\":\"click\","}}]}"#
        let rest = #"{"tool_calls":[{"index":0,"id":"a","function":{"name":"act","arguments":"\"id\":1}]}"}},{"index":1,"id":"b","function":{"name":"look","arguments":""}}]}"#
        for steps in [[.head(200)] + mixed, pieces(side.piece(same), side.piece(next)), pieces(side.piece(again), side.piece(rest))] {
            let mock = try await Mock(steps + [side.ends], side.says("Both."))
            let play = Play(chat(.fireworks, mock))
            #expect(await play.finish("click and look")?.text == "Both." && play.times("step") == 1 && play.times("see") == 3)
            let calls = mock.requests[1].body["messages"].items[2]["tool_calls"].items.map { $0["function"] }
            #expect(calls.map { $0["name"].string } == ["act", "look"] && calls[0]["arguments"].string == click.input)
            #expect(mock.requests[1].body["messages"].items.filter { $0["role"].string == "tool" }.count == 2)
        }
    }

    /// The longest answer can end in the middle of a call. That one must not run.
    @Test func aCallThatIsCutOffDoesNotRun() async throws {
        let steps = [.head(200)] + side.call("act", click.input, at: 0) + side.opens("look", at: 1) + side.grows(#"{"part":[1"#, at: 1) + [side.ends("length")]
        let mock = try await Mock(steps, side.says("One."))
        let play = Play(chat(.groq, mock))
        #expect(await play.finish("click and look")?.text == "One." && play.times("step") == 1)
        let sent = mock.requests[1].body["messages"].items
        #expect(sent[2]["tool_calls"].items.map { $0["function"]["name"].string } == ["act"] && sent.filter { $0["role"].string == "tool" }.count == 1)
    }

    /// All the room went into thinking, or into a call that is not complete. That is no request that worked.
    @Test func anAnswerThatIsCutOffTooEarlySaysSo() async throws {
        let half = side.grows(#"{"steps":[{"do":"cli"#, at: 0) + [side.ends("length")]
        for steps in [pieces(side.piece(#"{"reasoning_content":"hmm"}"#), side.piece("{}", "length")), [.head(200)] + side.opens("act", at: 0) + half,
                      pieces(side.piece(#"{"content":"I write it."}"#)) + side.opens("act", at: 0) + half] {
            let mock = try await Mock(steps, side.says("Now."))
            let play = Play(chat(.deepseek, mock))
            #expect(await play.finish("write a long letter")?.text == Trouble.cut.words("DeepSeek") && play.done?.ok == false)
            #expect(await play.finish("a short one")?.text == "Now.")
        }
    }

    /// The first call runs as soon as the next one begins.
    @Test func aWholeCallDoesNotWait() async throws {
        let steps = [.head(200)] + side.call("act", click.input, at: 0) + side.opens("look", at: 1) + [.wait(0.5)] + side.grows("{}", at: 1) + [side.ends]
        let mock = try await Mock(steps, side.says("Both."))
        let play = Play(chat(.together, mock))
        play.ask("click and look")
        #expect(await play.until { play.up.contains { $0["request"]["message"]["method"].string == "tools/call" } })
        #expect(!play.up.contains { $0["event"]["type"].string == "message_stop" })
        #expect(await play.until { play.done != nil } && play.done?.text == "Both.")
        #expect(mock.requests.count == 2)
    }

    @Test func anAnswerEndsInManyWays() async throws {
        let hello = side.piece(#"{"role":"assistant","content":"Hello."}"#)
        for end in [side.piece("{}", "stop"), side.piece("{}", "eos"), side.piece("{}", "length"), side.piece("{}", "model_length"), "[DONE]"] {
            let mock = try await Mock(pieces(hello, end))
            let play = Play(chat(.mistral, mock))
            #expect(await play.finish("hi")?.text == "Hello.", "\(end)")
            #expect(mock.requests.count == 1)
        }
        // What an answer cost comes last, with no choice or with the same reason again.
        let mock = try await Mock(pieces(hello, side.piece("{}", "stop"), side.piece(#"{"content":""}"#, "stop"), #"{"choices":[],"usage":{"total_tokens":1}}"#, "[DONE]"), side.says("Yes."))
        let play = Play(chat(.openrouter, mock))
        #expect(await play.finish("hi")?.text == "Hello." && play.results.count == 1)
        #expect(await play.finish("sure")?.text == "Yes." && play.results.count == 2)
        // An answer without words and calls would be an error in the next request.
        let empty = try await Mock(pieces(side.piece("{}", "stop")), side.says("Now."))
        let other = Play(chat(.mistral, empty))
        _ = await other.finish("hi")
        #expect(await other.finish("again")?.text == "Now.")
        #expect(!empty.requests[1].body["messages"].items.contains { $0["role"].string == "assistant" })
    }

    @Test func thinkingIsNotSpoken() async throws {
        // Mistral has lists, and some programs leave the thinking in front of the answer.
        let list = pieces(side.piece(#"{"content":[{"type":"thinking","thinking":[{"type":"text","text":"secret"}]}]}"#),
                          side.piece(#"{"content":[{"type":"thinking","thinking":[{"type":"text","text":"secret"}],"closed":true},{"type":"text","text":"Hel"}]}"#), side.piece(#"{"content":"lo."}"#))
        let marks = pieces(side.piece(#"{"content":"\n<th"}"#), side.piece(#"{"content":"ink>secret </thi"}"#), side.piece(#"{"content":"nk>\n\nHel"}"#), side.piece(#"{"content":"lo."}"#))
        for steps in [list, marks] {
            let mock = try await Mock(steps + [side.ends("stop")], side.says("Bye."))
            let play = Play(chat(.mistral, mock))
            #expect(await play.finish("hi")?.text == "Hello.")
            #expect(play.commands.filter { $0.do == "speak" }.compactMap(\.text).joined() == "Hello.")
            _ = await play.finish("bye")
            #expect(!String(decoding: mock.requests[1].body.data, as: UTF8.self).contains("secret "))
        }
        // An answer that only looks like it.
        let mock = try await Mock(pieces(side.piece(#"{"content":"<"}"#), side.piece(#"{"content":"3 to you."}"#, "stop")))
        let play = Play(chat(.mistral, mock))
        #expect(await play.finish("hi")?.text == "<3 to you.")
        #expect(mock.requests.count == 1)
    }

    /// OpenRouter has the thinking twice, and wants back the one with the signs, as it came.
    @Test func thinkingOfOpenRouterGoesBackWhole() async throws {
        let mock = try await Mock(pieces(
            side.piece(#"{"reasoning":"I ","reasoning_details":[{"type":"reasoning.text","text":"I ","signature":null,"format":"f","index":0}]}"#),
            side.piece(#"{"reasoning":"click","reasoning_details":[{"type":"reasoning.text","text":"click","format":"f","index":0}]}"#),
            side.piece(#"{"reasoning_details":[{"type":"reasoning.text","signature":"sig","format":"f","index":0},{"type":"reasoning.encrypted","data":"abc","id":"r1","index":1}]}"#),
            side.piece(#"{"reasoning_details":[{"type":"reasoning.encrypted","data":"def","id":"r2","index":1}]}"#))
            + side.call("act", click.input, at: 0) + [side.ends], side.says("ok"), side.says("Bye."))
        let play = Play(chat(.openrouter, mock))
        _ = await play.finish("click")
        _ = await play.finish("bye")
        let sent = mock.requests[1].body["messages"].items[2]
        #expect(sent["reasoning"].string.isEmpty && String(decoding: sent["reasoning_details"].data, as: UTF8.self) == #"[{"type":"reasoning.text","text":"I click","signature":"sig","format":"f","index":0},{"type":"reasoning.encrypted","data":"abc","id":"r1","index":1},{"type":"reasoning.encrypted","data":"def","id":"r2","index":1}]"#)
        #expect(mock.requests[2].body["messages"].items[2]["reasoning_details"].items.isEmpty)
    }
}
