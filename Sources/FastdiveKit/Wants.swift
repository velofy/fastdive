import CFastdive
import Foundation

/// How the person wants things done, in their own words. The rules are in `core/src/ways.rt`.
public enum Wants {
    public enum Said: Equatable {
        /// This is one, to keep.
        case add(String)
        /// It would be one, but it can't be kept.
        case never(No)
        /// It points at something that is there only now, or it is too long.
        case vague, long
        /// They want to hear them, or to look at them.
        case tell, show
        /// Forget these. There is none when the words fit none of them.
        case forget([Int])
        case all
        /// "Forget that." It counts only right after one was added.
        case that
    }

    public enum No: String {
        /// It would turn off a question.
        case asks
        /// It holds a password or the like.
        case secret
    }

    /// Most of them, and most letters of one.
    public static let most = 12, long = 160

    /// What the words want with them. Nil if they are about something else.
    public static func read(_ text: String, lines: [String]) -> Said? {
        guard let said = ask(["do": "read", "text": text, "lines": lines]) as? [String: Any] else { return nil }
        let text = said["text"] as? String ?? ""
        return switch said["do"] as? String {
        case "add": .add(text)
        case "never": No(rawValue: text).map(Said.never)
        case "vague": .vague
        case "long": .long
        case "tell": .tell
        case "show": .show
        case "forget": .forget((said["at"] as? [Int] ?? []).filter(lines.indices.contains))
        case "all": .all
        case "that": .that
        default: nil
        }
    }

    /// Why Fastdive can't take this one, wherever it was written.
    public static func weigh(_ line: String) -> No? { (ask(["do": "weigh", "text": line]) as? String).flatMap(No.init) }

    /// Those that matter to work without a screen: the language, the currency and the like.
    public static func forWork(_ lines: [String]) -> [String] { ask(["do": "work", "lines": lines]) as? [String] ?? [] }

    private static func ask(_ question: [String: Any]) -> Any? {
        guard let json = try? JSONSerialization.data(withJSONObject: question) else { return nil }
        var answer = Data(count: json.count * 2 + 200)
        while true {
            let room = answer.count
            let size = json.withUnsafeBytes { json in
                answer.withUnsafeMutableBytes { fd_ways(json.bindMemory(to: UInt8.self).baseAddress, json.count, $0.bindMemory(to: UInt8.self).baseAddress, room) }
            }
            if size <= room { return try? JSONSerialization.jsonObject(with: answer.prefix(size), options: .fragmentsAllowed) }
            answer = Data(count: size)
        }
    }
}
