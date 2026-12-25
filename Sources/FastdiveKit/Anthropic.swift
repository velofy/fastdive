import Foundation

/// The Messages API of Claude.
/// https://platform.claude.com/docs/en/build-with-claude/streaming
struct Anthropic: Provider {
    /// The usual one, the same as in `core/src/prompt.rt`.
    static let model = "claude-sonnet-5-6"

    var model = Self.model
    let name = "Claude"
    var host = URL(string: "https://api.anthropic.com")!
    let path = "v1/messages"
    var about: String { "v1/models/\(model)" }

    func sign(_ request: inout URLRequest, with key: String) {
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    }

    /// Everything up to here can be read from the cache next time.
    private static let cached: JSON = ["type": "ephemeral"]

    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON {
        var messages: [(role: JSON, content: [JSON])] = []
        func add(_ role: JSON, _ content: [JSON]) {
            guard !content.isEmpty else { return }
            if let last = messages.last, last.role.string == role.string {
                messages[messages.count - 1].content += content
            } else {
                messages.append((role, content))
            }
        }
        func mark() {
            guard let last = messages.last?.content.last else { return }
            messages[messages.count - 1].content[messages[messages.count - 1].content.count - 1] = last.with("cache_control", Self.cached)
        }
        for (i, turn) in turns.enumerated() {
            // What is over does not change any more. The turn that runs grows with every answer.
            if i == turns.count - 1 { mark() }
            add("user", turn.asked.map(content))
            for round in turn.rounds {
                add("assistant", round.said)
                add("user", round.calls.map { call in
                    [
                        "type": "tool_result", "tool_use_id": .text(call.id),
                        "content": .list((call.result?.parts ?? []).map(content)), "is_error": .init(booleanLiteral: call.result?.failed ?? true),
                    ]
                })
            }
        }
        mark()
        let body: JSON = [
            "model": .text(model),
            "max_tokens": 16000,
            "stream": true,
            "system": [["type": "text", "text": .text(system), "cache_control": Self.cached]],
            "tools": .list(tools.map {
                ["name": .text($0.name), "description": .text($0.description), "input_schema": $0.schema, "eager_input_streaming": true]
            }),
            "messages": .list(messages.map { ["role": $0.role, "content": .list($0.content)] }),
        ]
        // The newer models always may think. With low effort they hardly do.
        return takesEffort ? body.with("output_config", ["effort": "low"]) : body
    }

    /// The one old model that is still offered thinks only when it is told to, and knows no effort.
    /// https://platform.claude.com/docs/en/build-with-claude/effort
    private var takesEffort: Bool { !model.hasPrefix("claude-haiku-4") }

    /// https://platform.claude.com/docs/en/api/models/list
    var list: URL { host.appending(path: "v1/models").appending(queryItems: [URLQueryItem(name: "limit", value: "1000")]) }

    func models(_ answer: JSON) -> [Model] {
        answer["data"].items.filter { $0["lifecycle"].string != "retired" }.map { one in
            let name = one["display_name"].string
            return Model(one["id"].string, name.isEmpty ? Model.name(of: one["id"].string) : name.replacing("Claude ", with: ""),
                         sees: one["capabilities"]["image_input"]["supported"].bool ?? true)
        }
    }

    private func content(_ part: Part) -> JSON {
        switch part {
        case .text(let text): ["type": "text", "text": .text(text.isEmpty ? "-" : text)]
        case .picture(let type, let data): ["type": "image", "source": ["type": "base64", "media_type": .text(type), "data": data]]
        }
    }

    func reader() -> Reader { AnthropicReader() }

    /// Thinking counts only behind the exact words that it came after.
    /// https://platform.claude.com/docs/en/build-with-claude/preserved-thinking
    func lasts(_ part: JSON) -> Bool { !["thinking", "redacted_thinking"].contains(part["type"].string) }

    /// https://platform.claude.com/docs/en/api/errors
    func trouble(status: Int, body: JSON) -> Trouble? {
        Self.trouble(body["error"]) ?? (status >= 500 ? .busy : status == 401 ? .key : status == 429 ? .limit : nil)
    }

    static func trouble(_ error: JSON) -> Trouble? {
        let message = error["message"].string.lowercased()
        switch error["type"].string {
        case "authentication_error": return .key
        case "permission_error": return .shut
        case "billing_error": return .money
        case "not_found_error": return .model
        case "rate_limit_error": return error["details"]["error_code"].string == "enforced_spend_limit_reached" ? .money : .limit
        case "overloaded_error", "api_error", "timeout_error": return .busy
        case "invalid_request_error" where message.contains("credit balance") || message.contains("usage limits"): return .money
        // The strongest models are not for those who let Anthropic keep nothing.
        case "invalid_request_error" where message.contains("must have data retention enabled"): return .model
        default: return nil
        }
    }
}

/// The events are already in the words that the engine knows. This keeps what has to go back.
private final class AnthropicReader: Reader {
    private(set) var round = Round()
    private var block = JSON.null
    private var written = ""
    private var stop = ""

    func read(_ event: JSON) -> [Heard] {
        switch event["type"].string {
        case "content_block_start":
            (block, written) = (event["content_block"], "")
        case "content_block_delta":
            let delta = event["delta"]
            switch delta["type"].string {
            case "text_delta": written += delta["text"].string
            case "input_json_delta": written += delta["partial_json"].string
            case "thinking_delta": written += delta["thinking"].string
            case "signature_delta": block = block.with("signature", delta["signature"])
            default: break
            }
        case "content_block_stop":
            return [.event(event)] + close()
        case "message_delta":
            stop = event["delta"]["stop_reason"].string
        case "message_stop":
            let isCut = ["max_tokens", "model_context_window_exceeded"].contains(stop) && round.isEmpty
            return [.event(event), .ends(stop == "refusal" ? .blocked : isCut ? .cut : nil)]
        case "error":
            return [.ends(Anthropic.trouble(event["error"]) ?? .odd(event["error"]["type"].string))]
        case "ping":
            return []
        default:
            break
        }
        return [.event(event)]
    }

    private func close() -> [Heard] {
        switch block["type"].string {
        case "text":
            if written.isEmpty { return [] }
            round.text += written
            block = block.with("text", .text(written))
        case "thinking":
            block = block.with("thinking", .text(written))
        case "tool_use":
            let input = JSON.arguments(written)
            block = block.with("input", input)
            round.said.append(block)
            round.calls.append(Call(id: block["id"].string, name: block["name"].string, input: input))
            return [.call(round.calls[round.calls.count - 1])]
        default:
            break
        }
        round.said.append(block)
        return []
    }
}

extension JSON {
    /// The arguments of a call as a model wrote them. When they are not whole, the engine still
    /// has the steps that it could read on the way, so an empty object loses nothing.
    static func arguments(_ written: String) -> JSON {
        if case .object(let all)? = JSON(Data(written.utf8)) { .object(all) } else { .object([]) }
    }
}
