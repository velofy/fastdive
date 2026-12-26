import FastdiveKit
import Foundation

/// The Mac, the room and Claude in one, for tests of a whole conversation. Nothing is heard, spoken
/// or pressed.
@MainActor
final class Trial: Session {
    var onLine: ((Data) -> Void)?
    var onClose: ((String) -> Void)?
    /// Others can be heard too.
    var shared = false
    /// Another app listens to the microphone.
    var call = false
    var apps = ["Notes", "Safari"]
    /// What the engine sees each time, and what is under the place of a step.
    var screen: [String: Any] = ["app": "Notes", "bundle": "com.apple.Notes", "window": "Notes", "w": 1000, "h": 800, "pw": 500, "nodes": [
        ["i": 1, "r": "AXButton", "n": "New Note", "x": 10, "y": 10, "w": 80, "h": 20], ["i": 2, "r": "AXButton", "n": "Place Order", "x": 10, "y": 50, "w": 80, "h": 20],
    ]]
    /// What it finds on another display.
    var other: [String: Any] = [:]
    /// Where the person's pointer is, if they have used it.
    var pointer: CGPoint?
    /// Where they pointed for the last look. Nil is a look that is not about that.
    var pointed: [Finger.Point]?
    /// The person has pressed a key or a button since the last step.
    var touched = false
    /// The lines that went to Claude, and the steps that ran.
    private(set) var sent: [[String: Any]] = []
    private(set) var steps: [String] = []
    /// How each session began.
    private(set) var began: [[String]] = []
    /// Steps end only when `go` says so.
    var slow = false
    /// Changes the screen as a step does.
    var onStep: ((Command) -> Void)?
    private var waiting: [() -> Void] = []

    func here(_ node: Int?) -> [String: Any] {
        let nodes = screen["nodes"] as? [[String: Any]] ?? []
        var here = screen.filter { ["app", "bundle", "window", "dialog", "asks", "site", "tail"].contains($0.key) }
        if let node, nodes.indices.contains(node) { here["hit"] = ["r": nodes[node]["r"], "n": nodes[node]["n"]] }
        return here
    }

    func run(_ c: Command) async -> String? {
        steps.append(c.label ?? "")
        onStep?(c)
        if slow { await withCheckedContinuation { then in waiting.append { then.resume() } } }
        return nil
    }

    func go() {
        let all = waiting
        waiting = []
        all.forEach { $0() }
    }

    // MARK: Claude

    func start(arguments: [String], environment: [String: String]) {
        began.append(arguments)
        say(#"{"type":"control_response","response":{"subtype":"success","request_id":"start"}}"#)
    }

    func send(_ line: Data) { (try? JSONSerialization.jsonObject(with: line) as? [String: Any]).map { sent.append($0) } }
    func stop() {}

    private func say(_ line: String) { onLine?(Data(line.utf8)) }

    /// Claude calls a tool, with its input as JSON.
    func calls(_ tool: String, _ input: String) {
        say(#"{"type":"control_request","request_id":"q\#(sent.count)","request":{"subtype":"mcp_message","server_name":"mac","message":{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(input),"_meta":{"claudecode/toolUseId":"t\#(sent.count)"}}}}}"#)
    }

    /// Claude is done, with these words.
    func ends(_ text: String) { say(#"{"type":"result","subtype":"success","is_error":false,"result":"\#(text)"}"#) }

    /// The requests that Claude got, with all that stands before them.
    var requests: [String] {
        sent.filter { $0["type"] as? String == "user" }.compactMap { line in
            let content = (line["message"] as? [String: Any])?["content"] as? [[String: Any]]
            return content?.first { $0["type"] as? String == "text" }?["text"] as? String
        }
    }
}
