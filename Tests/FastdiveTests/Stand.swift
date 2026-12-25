import Foundation
import Network

/// Chert and LiveKit on this Mac, for tests: texts go out and come in, and a phone rings.
final class Stand: @unchecked Sendable {
    struct Request { let path: String, headers: [String: String], body: [String: Any] }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "stand")
    private let listener: NWListener
    private var items: [[String: Any]] = []
    private var got: [Request] = []
    private var events: [String] = []
    private var ended = ""
    /// What it answers to a text, and after how long.
    var status = 202
    var delay = 0.0
    var callStatus = 201

    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }
    var address: String { "ws://127.0.0.1:\(listener.port!.rawValue)" }
    /// The texts that the person has on their phone, the newest last.
    var texts: [String] { lock.withLock { items.reversed().filter { $0["direction"] as? String == "outbound" }.compactMap { $0["text"] as? String } } }
    subscript(_ i: Int) -> String { texts.dropFirst(i).first ?? "none" }
    func requests(_ end: String) -> [Request] { lock.withLock { got.filter { $0.path.hasSuffix(end) } } }

    init() async throws {
        let parameters = NWParameters.tcp
        // Nobody else can reach it.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: queue)
            take(connection, Data())
        }
        await withCheckedContinuation { up in
            listener.stateUpdateHandler = { if case .ready = $0 { up.resume() } }
            listener.start(queue: queue)
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    /// Somebody texts the line.
    func text(_ words: String, from: String = "0132", ago: Double = 0) { lock.withLock { add(words, "inbound", from, Date() - ago) } }
    /// The person takes the call, or it ends.
    func happens(_ event: String) { lock.withLock { events.append(event) } }
    func hangUp() { lock.withLock { ended = "remote_hangup" } }

    private func add(_ words: String, _ direction: String, _ from: String, _ at: Date) {
        items.insert(["id": UUID().uuidString, "line_id": "L", "direction": direction, "masked_recipient": "+1••••••\(from)", "text": words, "created_at": at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))], at: 0)
    }

    private func answer(_ request: Request) -> (Int, Any) {
        lock.withLock {
            got.append(request)
            switch request.path {
            case let p where p.hasSuffix("/shared-messages"):
                guard let words = request.body["text"] as? String else { return (200, ["items": Array(items.prefix(50))]) }
                guard status < 300 else { return (status, ["error": ["code": "no", "message": "Not now."]]) }
                add(words, "outbound", "0132", Date())
                return (status, [:])
            case let p where p.hasSuffix("/lines"): return (200, ["items": [["id": "L"]]])
            case let p where p.hasSuffix("/ListParticipants"): return (200, ["participants": [["identity": "agent-1", "tracks": [["sid": "T"]]]]])
            case let p where p.hasSuffix("/calls"): return (callStatus, callStatus < 300 ? ["data": ["id": "C1", "status": "allocating"]] : ["error": ["code": "line_busy", "message": "The line is busy."]])
            case let p where p.hasSuffix("/events"): return (200, ["data": ["call_id": "C1", "events": events.map { ["type": $0] }]])
            case let p where p.hasSuffix("/calls/C1"): return (200, ["data": ["id": "C1", "status": "x", "terminal_reason": ended.isEmpty ? NSNull() : ended as Any]])
            default: return (200, [:])
            }
        }
    }

    private func take(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else { return connection.cancel() }
            let all = before + data
            guard let gap = all.range(of: Data("\r\n\r\n".utf8)) else { return take(connection, all) }
            let lines = String(decoding: all[..<gap.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let headers = Dictionary(lines.dropFirst().map { line in
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return (parts[0].lowercased(), parts.count > 1 ? parts[1] : "")
            }) { $1 }
            let body = all[gap.upperBound...]
            guard body.count >= Int(headers["content-length"] ?? "0")! else { return take(connection, all) }
            let request = Request(path: String(lines[0].split(separator: " ")[1]), headers: headers, body: (try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any]) ?? [:])
            queue.asyncAfter(deadline: .now() + (request.body["text"] == nil ? 0 : delay)) {
                let (status, answer) = self.answer(request)
                let out = (try? JSONSerialization.data(withJSONObject: answer)) ?? Data()
                connection.send(content: Data("HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(out.count)\r\n\r\n".utf8) + out, completion: .contentProcessed { _ in })
                self.take(connection, Data())
            }
        }
    }
}
