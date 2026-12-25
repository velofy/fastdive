import CFastdive
import Foundation

/// The rules of dictation. See `core/src/dictate.rt`.
public enum Dictate {
    public enum Part: Equatable {
        case text(String), line, paragraph
        /// Take back the last piece.
        case scratch
        case stop
        /// What came after Fastdive's name.
        case ask(String)
    }

    /// Why nothing is written where the cursor is.
    public enum Shut: String { case `private`, question, terminal, password }

    /// Whether the words ask it to write down all that comes next.
    public static func starts(_ text: String) -> Bool { ask(["do": "starts", "text": text]) as? Bool ?? false }

    /// What to do with the words of somebody who dictates, in order.
    public static func read(_ text: String) -> [Part] {
        (ask(["do": "read", "text": text]) as? [[String: String]] ?? []).compactMap { part in
            let text = part["text"] ?? ""
            return switch part["do"] {
            case "text": .text(text)
            case "line": .line
            case "paragraph": .paragraph
            case "scratch": .scratch
            case "stop": .stop
            case "ask": .ask(text)
            default: nil
            }
        }
    }

    /// How a piece goes on after what stands before the cursor. A full stop is held back until it is
    /// clear that the person did not only take a breath.
    public static func fit(_ piece: String, after before: String, held: String) -> (text: String, held: String) {
        let fit = ask(["do": "fit", "before": before, "held": held, "text": piece]) as? [String: String]
        return (fit?["text"] ?? "", fit?["held"] ?? "")
    }

    public static func shut(_ spot: Spot) -> Shut? {
        let focus: [String: Any] = ["r": spot.role, "s": spot.sub, "n": spot.name]
        return (ask(["do": "shut", "app": spot.app, "bundle": spot.bundle, "locked": spot.locked, "focus": focus]) as? String).flatMap(Shut.init)
    }

    private static func ask(_ question: [String: Any]) -> Any? {
        guard let json = try? JSONSerialization.data(withJSONObject: question) else { return nil }
        var answer = Data(count: json.count * 2 + 200)
        while true {
            let room = answer.count
            let size = json.withUnsafeBytes { json in
                answer.withUnsafeMutableBytes { fd_dictate(json.bindMemory(to: UInt8.self).baseAddress, json.count, $0.bindMemory(to: UInt8.self).baseAddress, room) }
            }
            if size <= room { return try? JSONSerialization.jsonObject(with: answer.prefix(size), options: .fragmentsAllowed) }
            answer = Data(count: size)
        }
    }
}
