import Foundation
@testable import FastdiveKit
import Testing

/// Which model is asked, and in what way. The lists are as the documentation of each company shows them.
@MainActor
@Suite(.serialized)
struct ModelsTests {
    private let tools = [Tool(name: "look", description: "Looks.", schema: ["type": "object", "properties": [:]])]
    private let turns = [Turn(asked: [.text("first")], rounds: [Round(text: "ok")]), Turn(asked: [.picture(type: "image/jpeg", data: "QUJD"), .text("second")])]

    /// Runs with these defaults as the person has them, and puts them back.
    private func own(_ brains: Brain..., so: () async throws -> Void) async rethrows {
        let names = brains.flatMap { ["model.\($0.rawValue)", "sees.\($0.rawValue)"] }
        let before = names.map { UserDefaults.standard.object(forKey: $0) }
        names.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        defer { for (name, value) in zip(names, before) { UserDefaults.standard.set(value, forKey: name) } }
        try await so()
    }

    private func body(_ provider: Provider) -> JSON { provider.body(system: "s", tools: tools, turns: turns) }

    // MARK: The request

    @Test(arguments: Brain.claude.models.map(\.id) + ["claude-opus-5-5", "claude-haiku-4-5-20251001"])
    func claudeGetsWhatTheModelTakes(_ id: String) {
        let provider = Anthropic(model: id), body = body(provider)
        #expect(provider.about == "v1/models/\(id)" && body["model"].string == id)
        // The old Haiku refuses a request with an effort.
        #expect(body["output_config"]["effort"].string == (id.contains("haiku-4") ? "" : "low"))
        // Each of them takes a request that does not speak of thinking, and only some take one that does.
        guard case .object(let all) = body else { Issue.record("no object"); return }
        #expect(!all.contains { ["thinking", "temperature", "tool_choice"].contains($0.key) })
        #expect(body["tools"].items.allSatisfy { $0["eager_input_streaming"].bool == true })
    }

    @Test(arguments: Brain.openai.models.map(\.id) + ["gpt-5.6-sol", "gpt-5.5", "gpt-5.4-mini"])
    func openAIGetsWhatTheModelTakes(_ id: String) {
        let provider = OpenAI(model: id), body = body(provider)
        #expect(provider.about == "v1/models/\(id)" && body["model"].string == id && body["reasoning"]["effort"].string == "low")
        // Models before 5.6 know no marks.
        let marks = String(decoding: body.data, as: UTF8.self).components(separatedBy: "prompt_cache_breakpoint").count - 1
        #expect(marks == (["gpt-5.5", "gpt-5.4-mini"].contains(id) ? 0 : 2))
    }

    @Test(arguments: [("gemini-helium", true), ("gemini-3.5-flash-lite", true), ("gemini-4-neon", false), ("gemini-4-carbon", false), ("gemini-3.8-flash", false)])
    func geminiGetsWhatTheModelTakes(_ id: String, _ least: Bool) {
        let provider = Google(model: id), body = body(provider), how = body["generation_config"]
        #expect(provider.about == "v1beta/models/\(id)" && body["model"].string == id)
        // Neon and Carbon refuse a request with "minimal". What they think counts as output, so they get more room.
        #expect(how["thinking_level"].string == (least ? "minimal" : "low") && how["max_output_tokens"].int == (least ? 16000 : 32768))
    }

    // MARK: The pick

    @Test func theUsualOneComesFirstAndADearOneSaysSo() {
        #expect([Brain.code, .claude, .openai, .gemini].map { $0.models[0].id } == [Anthropic.model, Anthropic.model, OpenAI.model, Google.model])
        #expect(Anthropic().model == Anthropic.model && OpenAI().model == OpenAI.model && Google().model == Google.model)
        for brain in [Brain.code, .claude, .openai, .gemini] {
            #expect(Set(brain.models.map(\.id)).count == brain.models.count && brain.models.dropFirst().allSatisfy { !$0.note.isEmpty })
        }
        for (brain, id) in [(Brain.claude, "claude-fable-5-2"), (.openai, "gpt-6.3-astra"), (.gemini, "gemini-4-carbon"), (.code, "claude-fable-5-2")] {
            #expect(brain.models.first { $0.id == id }!.note.contains(" cost") || brain.models.first { $0.id == id }!.note.contains("Costs"))
        }
    }

    @Test func thePickIsAskedAndTheUsualOneComesBack() async {
        await own(.claude, .openai, .gemini) {
            for brain in [Brain.claude, .openai, .gemini] {
                #expect(brain.pick == brain.models[0].id && brain.provider!.about.hasSuffix("/\(brain.models[0].id)"))
                for model in brain.models.dropFirst() {
                    brain.pick = model.id
                    #expect(brain.model == model.name && brain.provider!.about.hasSuffix("/\(model.id)"))
                    #expect(body(brain.provider!)["model"].string == model.id)
                }
                brain.pick = brain.models[0].id
                #expect(UserDefaults.standard.object(forKey: "model.\(brain.rawValue)") == nil)
            }
            // One that is not in the short list any more, or never was.
            Brain.openai.pick = "gpt-5.6-sol"
            #expect(Brain.openai.model == "GPT-5.6 Sol" && body(Brain.openai.provider!)["model"].string == "gpt-5.6-sol")
            Brain.openai.pick = ""
            #expect(Brain.openai.pick == OpenAI.model && Brain.openai.model == "GPT-6.1 Terra")
        }
    }

    @Test func anUnknownModelHasAReadableName() {
        let all = [
            "claude-opus-5-5": "Opus 5.5", "claude-fable-5": "Fable 5", "claude-haiku-4-5-20251001": "Haiku 4.5", "gpt-6-sol": "GPT-6 Sol", "gpt-5.2": "GPT-5.2",
            "gemini-3.8-flash": "Gemini 3.8 Flash", "anthropic/claude-opus-5.6": "Opus 5.6", "moonshotai/kimi-k3.2-flash": "kimi-k3.2-flash",
            "gpt-oss-120b": "gpt-oss-120b", "gpt-": "gpt-", "claude": "claude", "-": "-", "": "",
        ]
        for (id, name) in all { #expect(Model.name(of: id) == name, "\(id)") }
    }

    // MARK: All that a key may use

    @Test func claudeTellsItsModels() async throws {
        let mock = try await Mock()
        mock.page("/v1/models?limit=1000", """
        {"data":[{"type":"model","id":"claude-opus-5-6","display_name":"Claude Opus 5.6","created_at":"2026-12-01T00:00:00Z","lifecycle":"active","capabilities":{"image_input":{"supported":true}}},
        {"type":"model","id":"claude-opus-5-5","display_name":"Claude Opus 5.5","lifecycle":"active","capabilities":{"image_input":{"supported":true}}},
        {"type":"model","id":"claude-old-1","display_name":"Claude Old 1","lifecycle":"retired"}],"has_more":false,"first_id":"a","last_id":"b"}
        """)
        let all = await Anthropic(host: mock.url).offers(key: secret)
        #expect(all.map(\.name) == ["Opus 5.6", "Opus 5.5"] && all.allSatisfy(\.sees))
        #expect(mock.all.count == 1 && mock.all[0].headers["x-api-key"] == secret && mock.requests.isEmpty)
        await own(.claude) { #expect(Brain.claude.known(all).map(\.note.isEmpty) == [false, true]) }
    }

    @Test func openAITellsItsModels() async throws {
        let mock = try await Mock()
        let good = ["gpt-6.3-astra", "gpt-6.1-terra", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.5", "gpt-5.4-mini", "gpt-5.2"]
        let others = ["gpt-6.2-cyber", "gpt-5.5-pro", "gpt-5.3-codex", "gpt-5.3-chat-latest", "chat-latest", "gpt-5.1", "gpt-5", "gpt-4.1", "gpt-4o", "gpt-4o-mini-tts", "gpt-oss-120b", "o3",
                      "gpt-image-2.6-flare", "gpt-realtime-2.1", "gpt-live-1.2", "gpt-audio-1.5", "gpt-transcribe", "gpt-daybreak-red-latest", "gpt-5.2-2025-12-11", "text-embedding-3-large",
                      "whisper-1", "tts-1", "omni-moderation-latest", "davinci-002"]
        mock.page("/v1/models", #"{"object":"list","data":["# + (good + others).map { #"{"id":"\#($0)","object":"model","created":1,"owned_by":"openai","shutdown_date":null}"# }.joined(separator: ",") + "]}")
        let all = await OpenAI(host: mock.url).offers(key: secret)
        #expect(all.map(\.id) == good && all[3].name == "GPT-5.6 Sol" && all[5].name == "GPT-5.4 Mini")
        #expect(mock.all[0].headers["authorization"] == "Bearer \(secret)")
    }

    @Test func googleTellsItsModels() async throws {
        let mock = try await Mock()
        func one(_ id: String, _ name: String, _ can: String = "generateContent") -> String {
            #"{"name":"models/\#(id)","version":"1","displayName":"\#(name)","inputTokenLimit":1048576,"supportedGenerationMethods":["\#(can)","countTokens"],"thinking":true}"#
        }
        mock.page("/v1beta/models?pageSize=1000", #"{"models":["# + [
            one("gemini-helium", "Gemini Helium"), one("gemini-3.8-flash", "Gemini 3.8 Flash"), one("gemini-2.5-flash", "Gemini 2.5 Flash"), one("gemini-flash-latest", "Gemini Flash Latest"),
            one("gemini-nano-banana-3", "Nano Banana 3"), one("gemini-3.1-flash-tts-preview", "Gemini 3.1 Flash TTS"), one("gemini-robotics-er-2-preview", "Robotics"),
            one("gemini-embedding-2", "Embedding", "embedContent"), one("gemini-3.5-live", "Live", "bidiGenerateContent"), one("gemma-4", "Gemma 4"),
        ].joined(separator: ",") + "]}")
        let all = await Google(host: mock.url).offers(key: secret)
        #expect(all.map(\.id) == ["gemini-helium", "gemini-3.8-flash"] && all[1].name == "Gemini 3.8 Flash")
        #expect(mock.all[0].headers["x-goog-api-key"] == secret && !mock.all[0].line.contains(secret))
    }

    /// Each answer tells other things about a model, and most of them tell little.
    @Test func theOtherCompaniesTellTheirs() async throws {
        let mock = try await Mock()
        let lists: [(String, String, [Model])] = [
            ("openrouter", """
            {"data":[{"id":"moonshotai/kimi-k3.2-flash","name":"MoonshotAI: Kimi K3.2 Flash","architecture":{"input_modalities":["text","image","video"],"output_modalities":["text"]},"supported_parameters":["tools","top_p"],"endpoints":["/api/v1/chat/completions","/api/v1/responses"]},
            {"id":"a/blind","name":"A: Blind","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"],"endpoints":["/api/v1/chat/completions"]},
            {"id":"a/no-tools","name":"A","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["top_p"],"endpoints":["/api/v1/chat/completions"]},
            {"id":"a/paints","name":"A","architecture":{"input_modalities":["text"],"output_modalities":["image"]},"supported_parameters":["tools"],"endpoints":["/api/v1/chat/completions"]},
            {"id":"a/later:batch","name":"A","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"],"endpoints":["/api/v1/batches"]}]}
            """, [Model("moonshotai/kimi-k3.2-flash", "MoonshotAI: Kimi K3.2 Flash"), Model("a/blind", "A: Blind", sees: false)]),
            ("mistral", """
            {"object":"list","data":[{"id":"m-large","object":"model","name":"m-large","capabilities":{"completion_chat":true,"function_calling":true,"vision":true},"type":"base"},
            {"id":"m-small","object":"model","name":null,"capabilities":{"completion_chat":true,"function_calling":true,"vision":false},"type":"base"},
            {"id":"m-plain","object":"model","capabilities":{"completion_chat":true,"function_calling":false,"vision":false}},
            {"id":"m-old","object":"model","capabilities":{"completion_chat":true,"function_calling":true},"archived":true}]}
            """, [Model("m-large", "m-large"), Model("m-small", "m-small", sees: false)]),
            ("deepseek", """
            {"object":"list","data":[{"id":"deepseek-flash","object":"model","owned_by":"deepseek","name":"DeepSeek-V4.1-Flash","input_modalities":["text","image"],"output_modalities":["text"]},
            {"id":"deepseek-v4-pro","object":"model","owned_by":"deepseek","name":"DeepSeek-V4-Pro","input_modalities":["text"],"output_modalities":["text"]}]}
            """, [Model("deepseek-flash", "DeepSeek-V4.1-Flash"), Model("deepseek-v4-pro", "DeepSeek-V4-Pro", sees: false)]),
            ("xai", """
            {"models":[{"id":"latest","object":"model","input_modalities":["text","image"],"output_modalities":["text"]},{"id":"grok-420-reasoning","object":"model","input_modalities":["text"],"output_modalities":["text"],"capabilities":{"reasoning_effort":["low"]}}]}
            """, [Model("latest", "latest"), Model("grok-420-reasoning", "grok-420-reasoning", sees: false)]),
            ("groq", """
            {"object":"list","data":[{"id":"gemma2-9b-it","object":"model","active":true,"context_window":8192},{"id":"gone-9b","object":"model","active":false},{"id":"whisper-large-v3","object":"model","active":true},{"id":"llama-guard-3-8b","object":"model","active":true}]}
            """, [Model("gemma2-9b-it", "gemma2-9b-it", sees: false)]),
            ("bare", #"[{"id":"zai-org/GLM-5.3-Flash","object":"model"},{"id":"zai-org/GLM-5.3-Flash","object":"model"}]"#, [Model("zai-org/GLM-5.3-Flash", "GLM-5.3-Flash", sees: false)]),
        ]
        for (name, answer, models) in lists {
            // Only some have another question for the key.
            let own = ["openrouter", "xai"].contains(name)
            mock.page("/\(name)/\(own ? "list" : "about")", answer)
            let company = Company(name: name, host: mock.url, about: "\(name)/about", list: own ? "\(name)/list" : nil, page: nil, models: [], goes: "")
            let all = await Chat(company, model: "x").offers(key: secret)
            #expect(all == models, "\(name)")
        }
        #expect(mock.all.allSatisfy { $0.headers["authorization"] == "Bearer \(secret)" && !$0.asks })
    }

    @Test func aListThatDoesNotComeIsEmpty() async throws {
        let mock = try await Mock()
        for (status, body) in [(401, #"{"error":{"code":"invalid_api_key"}}"#), (404, "no"), (500, "{}"), (200, "<html>"), (200, "{}"), (200, #"{"data":[{},{"id":7},null]}"#)] {
            mock.page("/v1/models", body, status: status)
            #expect(await OpenAI(host: mock.url).offers(key: secret).isEmpty, "\(status) \(body)")
            #expect(await Chat(Company(name: "x", host: mock.url, page: nil, models: [], goes: ""), model: "x").offers(key: secret).isEmpty, "\(status) \(body)")
        }
        #expect(await Brain.code.offers().isEmpty)
    }

    @Test func whatTheListToldOfItsEyesIsRemembered() async throws {
        await own(.mistral, .openai) {
            let offers = Brain.mistral.known([Model("new-1", "new-1"), Model("new-2", "new-2", sees: false), Model("mistral-large-4-0", "mistral-large-4-0", sees: false)])
            // What Fastdive knows counts for more.
            #expect(offers.map(\.sees) == [true, false, true] && offers[2].name == "Mistral Large 4")
            for one in offers {
                Brain.mistral.choose(one)
                #expect(Brain.mistral.pick == one.id && Brain.mistral.sees == one.sees && (Brain.mistral.provider as? Chat)?.sees == one.sees, "\(one.id)")
            }
            // It works for the others too, and the usual one comes back.
            Brain.openai.choose(Model("gpt-5.6-sol", "GPT-5.6 Sol"))
            #expect(Brain.openai.sees && Brain.openai.provider!.about == "v1/models/gpt-5.6-sol")
            Brain.openai.choose(Brain.openai.models[0])
            #expect(Brain.openai.sees && Brain.openai.pick == OpenAI.model)
        }
    }

    /// Where the lists are, as the table of the companies has it.
    @Test func eachListIsAtItsOwnCompany() {
        let all: [(Brain, String)] = [
            (.claude, "https://api.anthropic.com/v1/models?limit=1000"), (.openai, "https://api.openai.com/v1/models"),
            (.gemini, "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000"), (.deepseek, "https://api.deepseek.com/models"),
            (.openrouter, "https://openrouter.ai/api/v1/models"), (.groq, "https://api.groq.com/openai/v1/models"), (.xai, "https://api.grok.com/v1/language-models"),
        ]
        for (brain, list) in all { #expect(brain.provider?.list.absoluteString == list, "\(brain)") }
    }

    // MARK: A model that is gone

    @Test func aGoodKeyStaysGoodWithoutThePickedModel() async throws {
        let mock = try await Mock()
        let missing = #"{"error":{"message":"secret detail","type":"invalid_request_error","param":"model","code":"model_not_found"}}"#
        mock.page("/v1/models/gone", missing, status: 404)
        let (picked, usual) = (OpenAI(model: "gone", host: mock.url), OpenAI(host: mock.url))
        #expect(await picked.trouble(with: secret) == .model)
        #expect(await picked.trouble(with: secret, or: usual) == nil)
        mock.page("/v1/models/\(OpenAI.model)", #"{"error":{"code":"invalid_api_key"}}"#, status: 401)
        #expect(await picked.trouble(with: secret, or: usual) == .key)
        // The strongest models of Claude are not for those who let Anthropic keep nothing.
        let kept = JSON(Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"In order to access this model, your organization or workspace must have data retention enabled."}}"#.utf8))!
        #expect(Anthropic().trouble(status: 400, body: kept) == .model)
    }

    /// Claude Code is played by a small script here, with the end that the real one gave.
    @Test func claudeCodeGetsThePickAndTellsPlainlyThatItIsGone() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)")
        let ends = [
            #"{"stop_reason":"stop_sequence","is_error":true,"num_turns":1,"subtype":"success","api_error_status":404,"api_error_type":"not_found_error","result":"There's an issue with the selected model (gone). It may not exist or you may not have access to it.","type":"result"}"#,
            #"{"type":"result","is_error":true,"result":"Claude Opus is not available with the Claude Pro plan. If you have updated your subscription plan recently, run /logout and /login for the plan to take effect."}"#,
            #"{"type":"result","is_error":true,"result":"API Error: 400 Claude Code 2.1.219 does not support this model; version 2.1.255 or newer is required. Run 'claude update'."}"#,
            #"{"type":"result","is_error":true,"result":"Not logged in. Please run /login"}"#,
            #"{"type":"result","is_error":false,"result":"There's an issue with the selected model, says the window."}"#,
        ]
        try ("#!/bin/sh\necho \"$*\"\ncat <<'END'\n" + ends.joined(separator: "\n") + "\nEND\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        try await own(.code) {
            Brain.code.pick = "claude-opus-5-6"
            let session = Brain.code.session(with: file.path) {}
            var lines: [Data] = []
            session.onLine = { lines.append($0) }
            session.start(arguments: ["-p", "--model", Anthropic.model, "--effort", "low"], environment: [:])
            for _ in 0..<600 where lines.count < 6 { try await Task.sleep(for: .milliseconds(5)) }
            session.stop()
            try #require(lines.count == 6)
            #expect(String(decoding: lines[0], as: UTF8.self) == "-p --model claude-opus-5-6 --effort low")
            let said = lines.dropFirst().map { JSON($0)!["result"].string }
            #expect(said[0] == "Claude Code does not offer this model to you. Please choose another one." && said[1] == said[0])
            #expect(said[2] == "This model needs a newer Claude Code. Please update it, or choose another model.")
            #expect(lines[4...].map { String(decoding: $0, as: UTF8.self) } == Array(ends[3...]))
        }
    }
}
