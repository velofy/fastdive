import Foundation

/// A model that somebody can choose.
public struct Model: Identifiable, Equatable, Sendable {
    /// What the company calls it in a request.
    public let id: String
    /// What a person calls it.
    public let name: String
    /// Whether it can look at a picture of the screen.
    public let sees: Bool
    /// How it differs from the usual one, and what it costs next to it. Can be empty.
    public let note: String

    public init(_ id: String, _ name: String, sees: Bool = true, note: String = "") {
        (self.id, self.name, self.sees, self.note) = (id, name, sees, note)
    }

    /// What a person calls a model that Fastdive does not know, read from its ID.
    static func name(of id: String) -> String {
        let last = id.split(separator: "/").last.map(String.init) ?? id
        // Eight digits are the day when it was made.
        var words = last.components(separatedBy: "-").filter { !$0.isEmpty && ($0.count != 8 || Int($0) == nil) }
        guard words.count > 1, ["claude", "gemini"].contains(words[0]) || words[0] == "gpt" && words[1].first!.isNumber else { return last }
        let company = words.removeFirst()
        // Claude has 5-5 where people say 5.5.
        words = words.reduce(into: []) { all, word in
            if let before = all.last, before.count < 3, Int(before) != nil, Int(word) != nil { all[all.count - 1] += ".\(word)" } else { all.append(word) }
        }
        if company == "gpt" { words[0] = "GPT-\(words[0])" }
        if company == "gemini" { words.insert("Gemini", at: 0) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

public extension Brain {
    /// The models that Fastdive knows, with the usual one first. The others are stronger, faster or
    /// cheaper. Prices are next to the usual one, from the page of each company in December 2026.
    var models: [Model] {
        switch self {
        // https://code.claude.com/docs/en/model-config#fable-and-usage-credits
        case .code: [
            Model(Anthropic.model, "Sonnet 5.6"),
            Model("claude-opus-5-6", "Opus 5.6", note: "Stronger and slower. Some plans don’t have it, or only a little of it."),
            Model("claude-fable-5-2", "Fable 5.2", note: "The strongest, for hard work. It can cost extra on top of your plan, and nobody asks you first."),
            Model("claude-haiku-5-5", "Haiku 5.5", note: "The fastest, for simple things."),
        ]
        // https://platform.claude.com/docs/en/models/overview
        case .claude: [
            Model(Anthropic.model, "Sonnet 5.6"),
            Model("claude-opus-5-6", "Opus 5.6", note: "Stronger and slower. Costs twice as much."),
            Model("claude-fable-5-2", "Fable 5.2", note: "The strongest, for hard work. Slower, and costs four times as much."),
            Model("claude-haiku-5-5", "Haiku 5.5", note: "The fastest, for simple things. Costs about a twentieth."),
        ]
        case .codex: Codex.models
        // https://developers.openai.com/api/docs/models
        case .openai: [
            Model(OpenAI.model, "GPT-6.1 Terra"),
            Model("gpt-6.2-sol", "GPT-6.2 Sol", note: "Stronger. Costs twice as much."),
            Model("gpt-6.3-astra", "GPT-6.3 Astra", note: "The strongest, for hard work. Costs eight times as much."),
            Model("gpt-6-luna", "GPT-6 Luna", note: "For simple things. Costs a tenth."),
        ]
        // https://aistudio.google.com/docs/choosing-a-model
        case .gemini: [
            Model(Google.model, "Gemini Helium"),
            Model("gemini-4-neon", "Gemini Neon", note: "Stronger. Costs twice as much, and a free key can’t use it."),
            Model("gemini-4-carbon", "Gemini Carbon", note: "For hard work, and slow. Costs almost three times as much, and a free key can’t use it."),
            Model("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite", note: "The fastest, for simple things. Costs a third or less."),
        ]
        case .other: []
        default: company?.models ?? []
        }
    }

    /// The model in use, as the company calls it. The usual one, unless the person picked another.
    /// It counts from the next session on, so `Dive.reconnect` has to follow.
    var pick: String {
        get { UserDefaults.standard.string(forKey: "model.\(rawValue)") ?? models.first?.id ?? "" }
        nonmutating set { UserDefaults.standard.set(newValue == models.first?.id || newValue.isEmpty ? nil : newValue, forKey: "model.\(rawValue)") }
    }

    /// The name of the model in use.
    var model: String { models.first { $0.id == pick }?.name ?? Model.name(of: pick) }

    /// Whether the model in use can look at a picture of the screen.
    var sees: Bool { models.first { $0.id == pick }?.sees ?? !blind.contains(pick) }

    /// Those that the company offered and that see no pictures. Only its list tells, and a pick from
    /// there has to work without asking again.
    private var blind: [String] {
        get { UserDefaults.standard.stringArray(forKey: "blind.\(rawValue)") ?? [] }
        nonmutating set { UserDefaults.standard.set(newValue.isEmpty ? nil : newValue, forKey: "blind.\(rawValue)") }
    }

    /// All models that the company offers for this key, asked for free. Empty when it does not tell.
    @MainActor
    func offers() async -> [Model] {
        switch self {
        // It has no list, so those that Fastdive knows are all.
        case .code: return []
        case .codex:
            guard let path = await Task.detached(operation: { Codex.check().means }).value else { return [] }
            return await Codex.offers(path)
        default: break
        }
        // macOS may ask the person before it gives the key out.
        let key = await Task.detached { Keychain.own.read(rawValue) }.value ?? ""
        guard let provider, !key.isEmpty || self == .other, Self.plain(key) else { return [] }
        return keep(await provider.offers(key: key))
    }

    /// Those that Fastdive knows keep their names and notes.
    internal func keep(_ offers: [Model]) -> [Model] {
        if !offers.isEmpty { blind = offers.filter { !$0.sees }.map(\.id) }
        return offers.map { one in models.first { $0.id == one.id } ?? one }
    }
}

extension Provider {
    /// OpenAI has its list beside the place where requests go, and the others do as OpenAI does.
    var list: URL { host.appending(path: path.replacingOccurrences(of: "chat/completions", with: "models")) }

    /// Reads the list of a company with the form of OpenAI. Each adds what it likes, or nothing:
    /// https://openrouter.ai/docs/api_reference/models
    /// https://docs.mistral.ai/api/endpoint/models
    /// https://api-docs.deepseek.com/api/list-models
    /// https://docs.x.ai/developers/rest-api-reference/inference/models
    /// https://console.groq.com/docs/api-reference#models-list
    func models(_ answer: JSON) -> [Model] {
        (answer["data"].items + answer.items).compactMap { one in
            let id = one["id"].string, can = one["capabilities"], form = one["architecture"]
            let takes = (one["input_modalities"].items + form["input_modalities"].items).map(\.string)
            let gives = (one["output_modalities"].items + form["output_modalities"].items).map(\.string)
            let knobs = one["supported_parameters"].items.map(\.string), doors = one["endpoints"].items.map(\.string)
            guard Self.talks(id), one["active"].bool != false, one["archived"].bool != true,
                  can["completion_chat"].bool != false, can["function_calling"].bool != false,
                  gives.isEmpty || gives.contains("text"), knobs.isEmpty || knobs.contains("tools"),
                  doors.isEmpty || doors.contains(where: { $0.hasSuffix("/chat/completions") }), one["image_price"].int == nil
            else { return nil }
            return Model(id, one["name"].string.isEmpty ? Model.name(of: id) : one["name"].string,
                         sees: takes.isEmpty ? can["vision"].bool ?? true : takes.contains("image"))
        }
    }

    /// Whether this can be a model to talk to, by its name. Most lists tell nothing else.
    static func talks(_ id: String) -> Bool {
        let id = id.lowercased()
        let others = ["embed", "whisper", "speech", "audio", "transcri", "translat", "realtime", "image", "imagine", "banana", "video", "rerank", "moderation", "guard", "robotics", "computer-use", "deep-research"]
        let words = id.split { !$0.isLetter && !$0.isNumber }
        return !id.isEmpty && !others.contains(where: id.contains) && !["tts", "ocr", "live"].contains(where: words.contains)
    }

    /// All models that this key may use, each once. Empty when the company does not tell.
    @MainActor
    func offers(key: String) async -> [Model] {
        let answer = await ask(list, key: key)
        guard trouble(answer) == nil, let said = JSON(answer.body) else { return [] }
        var seen = Set<String>()
        return models(said).filter { seen.insert($0.id).inserted }
    }

    /// What is wrong with this key, asked for free. A key is good, also when it may not use the model
    /// that was picked, as long as it may use the usual one.
    @MainActor
    func trouble(with key: String, or usual: Provider? = nil) async -> Trouble? {
        let trouble = trouble(await ask(host.appending(path: about), key: key))
        guard trouble == .model, let usual else { return trouble }
        return await usual.trouble(with: key)
    }

    /// Asks something that costs nothing.
    @MainActor
    func ask(_ url: URL, key: String) async -> Channel.Answer {
        let channel = Channel()
        defer { channel.close() }
        return await withCheckedContinuation { done in channel.send(request(url, key: key)) { done.resume(returning: $0) } }
    }
}
