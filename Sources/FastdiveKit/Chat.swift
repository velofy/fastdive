import Foundation

/// The Chat Completions of OpenAI, which most other companies take too. Where they differ from each
/// other, `Company` says how.
/// https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create
struct Chat: Provider {
    let company: Company
    let model: String
    /// Whether the model can look at a picture.
    let sees: Bool
    /// Names this talk, and says nothing about the person.
    private let talk = UUID().uuidString

    init(_ company: Company, model: String, sees: Bool? = nil) {
        (self.company, self.model) = (company, model)
        self.sees = sees ?? company.models.first { $0.id == model }?.sees ?? false
    }

    var name: String { company.name }
    var host: URL { company.host }
    var path: String { company.path }
    var about: String { company.about }

    func sign(_ request: inout URLRequest, with key: String) {
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.timeoutInterval = company.patience
    }

    // MARK: The request

    /// Many of these models learned to give places as parts of a thousand.
    private static let places = "x and y are always pixels of the picture, as in the list. Never give them as parts of a thousand."
    /// The engine speaks of a picture everywhere, so this has to be plain.
    private static let blind = """
        You can't see pictures. Wherever a picture of the screen is mentioned, you get only the numbered list of the controls, also from look. \
        So take each control by its id, and never give x and y, because you would only guess. If what you need is not in the list, try a key, \
        a menu or scroll, or say that you can't see it. Do not draw with scribble. You may only mark a control with it, by its id. \
        When they ask how something looks, say that you can't see pictures, and that they can choose a model that can.
        """

    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON {
        // The oldest pictures go first when there are too many, and several at once, because each time
        // all of the rest has to be read anew.
        let all = turns.reduce(0) { $0 + $1.pictures }, few = max(1, company.pictures / 2)
        var gone = sees ? max(0, all - company.pictures + few - 1) / few * few : all

        /// The words of these parts, and the pictures that can go along.
        func sort(_ parts: [Part]) -> (words: String, pictures: [JSON]) {
            var words: [String] = [], pictures: [JSON] = []
            for part in parts {
                switch part {
                case .text(let text): words.append(text)
                case .picture where gone > 0:
                    gone -= 1
                    words.append(sees ? "(The picture was here. A newer one follows.)" : "(A picture was here. You can't see it.)")
                case .picture(let type, let data):
                    guard case .atom(let raw) = data else { continue }
                    pictures.append(["type": "image_url", "image_url": ["url": .atom(Data("\"data:\(type);base64,".utf8) + raw.dropFirst())]])
                }
            }
            let all = words.joined(separator: "\n\n")
            return (all.isEmpty ? "-" : all, pictures)
        }

        func message(_ role: JSON, _ words: String, _ pictures: [JSON]) -> JSON {
            // Some take only a string when there is no picture.
            ["role": role, "content": pictures.isEmpty ? .text(words) : .list(pictures + [["type": "text", "text": .text(words)]])]
        }

        var messages: [JSON] = [["role": "system", "content": .text(system + "\n\n" + (sees ? Self.places : Self.blind))]]
        for turn in turns {
            let asked = sort(turn.asked)
            messages.append(message("user", asked.words, asked.pictures))
            for round in turn.rounds {
                // An answer without words and calls would be an error.
                if round.said.contains(where: Self.isAnswer) { messages.append(Self.whole(round.said)) }
                var after: [JSON] = []
                for call in round.calls {
                    // There is no sign for a call that failed. Its words say so.
                    let result = sort(call.result?.parts ?? [])
                    let shows = company.showsResults || result.pictures.isEmpty
                    messages.append(message("tool", result.words, shows ? result.pictures : []).with("tool_call_id", .text(call.id)))
                    // Nothing may stand between the results.
                    if !shows { after += [["type": "text", "text": .text("(The picture that belongs to the result of \(call.name).)")]] + result.pictures }
                }
                if !after.isEmpty { messages.append(["role": "user", "content": .list(after)]) }
            }
        }

        var body: JSON = [
            "model": .text(model),
            "stream": true,
            // A strict tool must always get all of its fields, and each of them takes time to write.
            "tools": .list(tools.map {
                ["type": "function", "function": ["name": .text($0.name), "description": .text($0.description), "parameters": $0.schema.typed]]
            }),
            "messages": .list(messages),
        ]
        body = body.with(company.most.name, .init(integerLiteral: company.most.tokens))
        if company.keepsTalk { body = body.with("prompt_cache_key", .text(talk)) }
        if let first = company.askToKeep, model.hasPrefix(first) { body = body.with("cache_control", ["type": "ephemeral"]) }
        for more in [company.more, company.calm[model] ?? company.calm[""] ?? [:]] {
            if case .object(let all) = more { all.forEach { body = body.with($0.key, $0.value) } }
        }
        return body
    }

    // MARK: The answer

    func reader() -> Reader { ChatReader(company.thinking) }

    /// The thinking of an answer is a part of its own until it goes back.
    fileprivate static func isAnswer(_ part: JSON) -> Bool { !part["role"].string.isEmpty }

    private static func whole(_ said: [JSON]) -> JSON {
        said.reduce(["role": "assistant"]) { all, part in
            guard case .object(let fields) = part else { return all }
            return fields.reduce(all) { $0.with($1.key, $1.value) }
        }
    }

    func lasts(_ part: JSON) -> Bool { company.thinking == .always || Self.isAnswer(part) }

    func trouble(status: Int, body: JSON) -> Trouble? { Self.trouble(body, status) }

    /// Each company has a form of its own for errors: an object, only its words, or all at the top.
    fileprivate static func trouble(_ body: JSON, _ status: Int) -> Trouble? {
        let error = if case .object = body["error"] { body["error"] } else { body }
        let code = error["code"].string.isEmpty ? error["type"].string : error["code"].string
        let message = [error["message"], error["error"], error["detail"]].map(\.string).joined(separator: " ").lowercased()
        func says(_ all: String...) -> Bool { all.contains(where: message.contains) }

        // Whatever the status is, these are certain.
        switch code {
        case "invalid_api_key", "wrong_api_key": return .key
        case "model_not_found": return .model
        case "insufficient_quota": return .money
        case "content_filter", "content_policy_violation": return .blocked
        default: break
        }
        // OpenRouter says why it does not pass something on. DeepSeek and xAI use the status of a bad request.
        if !error["metadata"]["reasons"].items.isEmpty || says("content exists risk") { return .blocked }
        if status == 400, says("incorrect api key", "invalid api key") { return .key }
        if status == 400, says("model not exist", "invalid model") { return .model }
        // Ollama, for a model that somebody typed.
        if status == 400, says("does not support tools") { return .tools }
        switch status {
        case 401: return .key
        case 402: return .money
        // Fireworks has 412 for an account that is closed for now.
        case 403, 412: return .shut
        case 404: return .model
        case 413: return .limit
        case 429:
            // Mistral has the same status for itself.
            if says("capacity") { return .busy }
            return says("per day", "per-day") ? .day : .limit
        case 408, 500...: return .busy
        default: break
        }
        // In the middle of an answer there is only the code.
        if code.hasPrefix("rate_limit") { return .limit }
        return code.contains("overloaded") || code.contains("unavailable") || code.contains("server_error") ? .busy : nil
    }
}

private extension Turn {
    var pictures: Int {
        (asked + rounds.flatMap { $0.calls.flatMap { $0.result?.parts ?? [] } }).count { if case .picture = $0 { true } else { false } }
    }
}

/// Tells the engine about such an answer in the words of the Claude API.
/// https://developers.openai.com/api/reference/resources/chat/subresources/completions/streaming-events
private final class ChatReader: Reader {
    private(set) var round = Round()
    private let thinking: Company.Thinking
    private var began = false
    private var calls: [Written] = []
    /// The thinking, under the names that the company has for it.
    private var thoughts: [(key: String, value: String)] = []
    private var details: [JSON] = []
    /// The first words, for as long as they can still be thinking.
    private var first: String? = ""

    private struct Written {
        let place: Int?
        var id: String
        let name: String
        var input = ""
        var given = false
    }

    init(_ thinking: Company.Thinking) { self.thinking = thinking }

    func read(_ event: JSON) -> [Heard] {
        // An error can stand beside the last piece of an answer.
        let error = event["error"], code = error["code"]
        if !error.string.isEmpty || !code.string.isEmpty || code.int != nil || !error["message"].string.isEmpty {
            let name = code.string.isEmpty ? code.int.map(String.init) ?? error["type"].string : code.string
            return [.ends(Chat.trouble(event, code.int ?? 0) ?? .odd(name.isEmpty ? "error" : name))]
        }
        // Most end with a reason, and this comes too late. Some have only this.
        if event.string == "[DONE]" { return end("") }
        var heard: [Heard] = began ? [] : [.event(["type": "message_start", "message": ["usage": [:]]])]
        began = true
        // The last piece can have only what the answer cost.
        guard let choice = event["choices"].items.first else { return heard }
        let delta = choice["delta"]
        if !delta["refusal"].string.isEmpty { return heard + [.ends(.blocked)] }
        think(delta)
        let words = words(delta["content"])
        if !words.isEmpty {
            round.text += words
            heard.append(.event(["type": "content_block_delta", "delta": ["type": "text_delta", "text": .text(words)]]))
        }
        for piece in delta["tool_calls"].items { heard += call(piece) }
        let why = choice["finish_reason"].string
        return why.isEmpty ? heard : heard + end(why)
    }

    // MARK: Words and thinking

    /// Mistral can send a list of parts. Some programs leave the thinking in front of the answer, and
    /// nobody wants to hear it.
    private func words(_ content: JSON) -> String {
        let more = content.items.isEmpty ? content.string : content.items.map { $0["type"].string == "text" ? $0["text"].string : "" }.joined()
        guard let before = first else { return more }
        let all = before + more
        first = all
        let start = all.drop(while: \.isWhitespace)
        if "<think>".hasPrefix(start) { return "" }
        guard start.hasPrefix("<think>") else {
            first = nil
            return all
        }
        guard let end = start.range(of: "</think>") else { return "" }
        first = nil
        return String(start[end.upperBound...].drop(while: \.isWhitespace))
    }

    private func think(_ delta: JSON) {
        guard thinking != .never else { return }
        for name in ["reasoning_content", "reasoning"] where !delta[name].string.isEmpty {
            if let i = thoughts.firstIndex(where: { $0.key == name }) { thoughts[i].value += delta[name].string } else { thoughts.append((name, delta[name].string)) }
        }
        // OpenRouter wants these back as they came. Only pieces of the same text become one.
        // https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
        for piece in delta["reasoning_details"].items {
            let name = ["reasoning.text": "text", "reasoning.summary": "summary"][piece["type"].string]
            guard let name, let last = details.last, last["type"].string == piece["type"].string, last["index"].int == piece["index"].int else {
                details.append(piece)
                continue
            }
            var whole = last.with(name, .text(last[name].string + piece[name].string))
            for sign in ["signature", "id"] where !piece[sign].string.isEmpty { whole = whole.with(sign, piece[sign]) }
            details[details.count - 1] = whole
        }
    }

    // MARK: Calls

    private func call(_ piece: JSON) -> [Heard] {
        let (id, name) = (piece["id"].string, piece["function"]["name"].string)
        // They come as a string, and from some as they are.
        let more = if case .object = piece["function"]["arguments"] { String(decoding: piece["function"]["arguments"].data, as: UTF8.self) } else { piece["function"]["arguments"].string }
        var heard: [Heard] = []
        // Some leave out the place, or give the same one to all calls. A new name with a new id is a new call.
        var at = calls.lastIndex { piece["index"].int == nil || $0.place == piece["index"].int }
        if let known = at, !name.isEmpty, !id.isEmpty, calls[known].id != id { at = nil }
        if at == nil {
            guard !name.isEmpty else { return [] }
            // A call that is whole by now gets nothing more.
            heard += give { JSON(Data($0.utf8)) != nil }
            calls.append(Written(place: piece["index"].int, id: id.isEmpty ? "call_\(UUID().uuidString.prefix(8))" : id, name: name))
            heard.append(.event(["type": "content_block_start", "content_block": ["type": "tool_use", "id": .text(calls[calls.count - 1].id), "name": .text(name)]]))
        }
        let i = at ?? calls.count - 1
        guard !more.isEmpty, !calls[i].given else { return heard }
        calls[i].input += more
        // The engine adds a piece to the call that began last. Any other call is read when it is complete.
        if i == calls.count - 1 { heard.append(.event(["type": "content_block_delta", "delta": ["type": "input_json_delta", "partial_json": .text(more)]])) }
        return heard
    }

    /// Gives the engine those calls that are complete.
    private func give(_ isWhole: (String) -> Bool) -> [Heard] {
        calls.indices.filter { !calls[$0].given && isWhole(calls[$0].input) }.map { i in
            calls[i].given = true
            round.calls.append(Call(id: calls[i].id, name: calls[i].name, input: .arguments(calls[i].input)))
            return .call(round.calls[round.calls.count - 1])
        }
    }

    // MARK: The end

    private func end(_ why: String) -> [Heard] {
        switch why {
        case "content_filter": return [.ends(.blocked)]
        // DeepSeek ran out of room, or stopped by itself.
        case "insufficient_system_resource", "aborted": return [.ends(.busy)]
        case "error": return [.ends(.odd(why))]
        default: break
        }
        // A call that was cut off at the longest answer never runs.
        let isCut = why == "length" || why == "model_length"
        let heard = give { !isCut || JSON(Data($0.utf8)) != nil }
        // Without a call that can run, or any words, it would look as if all was done.
        if isCut, round.calls.isEmpty, round.text.isEmpty || !calls.isEmpty { return [.ends(.cut)] }
        if thinking != .never {
            let own = details.isEmpty ? thoughts.map { (key: $0.key, value: JSON.text($0.value)) } : [(key: "reasoning_details", value: .list(details))]
            if !own.isEmpty { round.said.append(.object(own)) }
        }
        if !round.text.isEmpty || !round.calls.isEmpty {
            var answer: JSON = ["role": "assistant", "content": round.text.isEmpty ? .null : .text(round.text)]
            if !round.calls.isEmpty {
                // Each goes back as it was written, unless that is no JSON.
                answer = answer.with("tool_calls", .list(calls.filter(\.given).map { call in
                    ["id": .text(call.id), "type": "function",
                     "function": ["name": .text(call.name), "arguments": .text(JSON(Data(call.input.utf8)) == nil ? "{}" : call.input)]]
                }))
            }
            round.said.append(answer)
        }
        return heard + [.ends(nil)]
    }
}
