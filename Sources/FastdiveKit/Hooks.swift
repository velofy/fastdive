import Darwin
import Foundation

/// The settings file of a coding agent, where Fastdive adds its hooks and takes them out again.
///
/// The file belongs to the person. So this changes only the places where the hooks stand, leaves
/// every other byte as it is, and touches nothing that it does not understand.
public struct Hooks {
    public enum Agent: String, CaseIterable, Sendable {
        case claude, codex
        public var name: String { self == .claude ? "Claude Code" : "Codex" }
        var folder: String { "." + rawValue }
        var file: String { self == .claude ? "settings.json" : "hooks.json" }
    }

    public enum Trouble: Error, Equatable {
        /// The file is not clean JSON, or its hooks look different from what the agent describes.
        case odd
        /// The file cannot be written, for example because another program keeps it.
        case locked
        /// Something else wrote the file at the same moment.
        case busy
    }

    public let agent: Agent
    private let home: URL
    /// Where Fastdive keeps the link to the hook, the socket and a copy of the old settings.
    public let folder: URL

    public init(_ agent: Agent, home: URL) {
        (self.agent, self.home) = (agent, home)
        folder = home.appending(path: "Library/Application Support/Fastdive")
    }

    private var file: URL { home.appending(path: agent.folder).appending(path: agent.file) }
    private var copy: URL { folder.appending(path: "\(agent.rawValue)-\(agent.file).before") }

    /// The person uses this agent.
    public var isThere: Bool { FileManager.default.fileExists(atPath: home.appending(path: agent.folder).path) }

    /// The hooks are in the file now.
    public var isOn: Bool { ((try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self).contains(Self.mark) }) ?? false }

    // MARK: What is added

    private static let mark = "/Library/Application Support/Fastdive/fastdive-hook"

    /// It is quiet when Fastdive is gone, and it works in sh, zsh and fish. The path is a link that
    /// Fastdive renews, so the line stays the same wherever the app is. Codex trusts only that line.
    private func command(_ kind: String) -> String {
        let hook = "\"$HOME\(Self.mark)\""
        return "[ ! -x \(hook) ] || exec \(hook) \(agent.rawValue) \(kind)"
    }

    private var groups: [(event: String, text: String)] {
        func group(_ kind: String, _ timeout: Int, _ more: String = "") -> String {
            let line = command(kind).replacingOccurrences(of: "\"", with: "\\\"")
            return #"{ "hooks": [{ "type": "command", "command": "\#(line)", "timeout": \#(timeout)\#(more) }] }"#
        }
        // Claude Code shows its own question while the hook waits. Codex does so only after it.
        let asks = [("PermissionRequest", group("ask", agent == .claude ? 300 : 60))]
        let tells = ["SessionStart", "UserPromptSubmit", "Stop", "Interrupt", "SessionEnd"].map { ($0, group("tell", 3)) }
        guard agent == .claude else { return asks + tells }
        return asks + tells + [("StopFailure", group("tell", 3))] + ["PostToolUse", "PostToolUseFailure"].map { ($0, group("tell", 10, #", "async": true"#)) }
    }

    // MARK: On and off

    public func switchOn() throws { try change(adding: true) }
    public func switchOff() throws { try change(adding: false) }

    /// Makes the link to the hook in the app, which may have moved.
    public func link(to hook: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appending(path: "fastdive-hook").path, new = link + ".new"
        unlink(new)
        guard symlink(hook.path, new) == 0, rename(new, link) == 0 else { throw Trouble.locked }
    }

    private func change(adding: Bool) throws {
        // The file may be a link to where the person keeps such files. Then the real one changes.
        var info = stat()
        let there = lstat(file.path, &info) == 0
        guard let real = there ? realpath(file.path, nil).map({ path in defer { free(path) }; return String(cString: path) }) : file.path else { throw Trouble.odd }
        let old = there ? FileManager.default.contents(atPath: real) : Data()
        guard let old else { throw Trouble.locked }
        if !there, !adding { return }
        var text = try JSONText(old.isEmpty || old.allSatisfy { [9, 10, 13, 32].contains($0) } ? Data("{}\n".utf8) : old)
        try text.remove(Self.mark)
        if adding { for g in groups { try text.add(g.text, to: g.event) } }
        guard try JSONText(text.data).isClean, text.data != old else {
            if text.data == old { return }
            throw Trouble.odd
        }
        if adding, !isOn {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: copy)
            if there, !FileManager.default.createFile(atPath: copy.path, contents: old, attributes: [.posixPermissions: 0o600]) { throw Trouble.locked }
        }
        // It was made for the hooks, so it goes with them.
        if !adding, text.isEmpty, !FileManager.default.fileExists(atPath: copy.path) {
            guard unlink(real) == 0 else { throw Trouble.locked }
            return
        }
        try write(text.data, over: old, at: real, there: there)
    }

    private func write(_ new: Data, over old: Data, at path: String, there: Bool) throws {
        if there, access(path, W_OK) != 0 { throw Trouble.locked }
        let next = path + ".fastdive"
        unlink(next)
        guard FileManager.default.createFile(atPath: next, contents: new, attributes: [.posixPermissions: 0o600]) else { throw Trouble.locked }
        defer { unlink(next) }
        if there, copyfile(path, next, nil, copyfile_flags_t(COPYFILE_SECURITY | COPYFILE_XATTR)) != 0 { throw Trouble.locked }
        utimes(next, nil)
        guard !there && !FileManager.default.fileExists(atPath: path) || FileManager.default.contents(atPath: path) == old else { throw Trouble.busy }
        guard rename(next, path) == 0 else { throw Trouble.locked }
    }
}

/// A JSON file as text. It finds the places in it, and changes them without a look at the rest.
struct JSONText {
    private var b: [UInt8]
    var data: Data { Data(b) }

    init(_ data: Data) throws {
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw Hooks.Trouble.odd }
        b = [UInt8](data)
        guard b.first(where: { ![9, 10, 13, 32].contains($0) }) == UInt8(ascii: "{") else { throw Hooks.Trouble.odd }
        // Foundation takes a comma before a bracket. The agents may not.
        var quoted = false, escaped = false, last: UInt8 = 0
        for c in b where ![9, 10, 13, 32].contains(c) {
            if !quoted, last == UInt8(ascii: ","), c == UInt8(ascii: "}") || c == UInt8(ascii: "]") { throw Hooks.Trouble.odd }
            if escaped { escaped = false } else if quoted, c == UInt8(ascii: "\\") { escaped = true } else if c == UInt8(ascii: "\"") { quoted.toggle() }
            last = quoted ? 0 : c
        }
    }

    private struct Part {
        var key = ""
        /// From the key, or from the value in a list.
        var start: Int
        var value: Range<Int>
    }

    private func skip(_ i: Int) -> Int { b[i...].firstIndex { ![9, 10, 13, 32].contains($0) } ?? b.count }

    /// The end of the value that starts here. The text is known to be JSON.
    private func end(_ start: Int) -> Int {
        var i = start, depth = 0, quoted = false
        while i < b.count {
            let c = b[i]
            if quoted {
                if c == UInt8(ascii: "\\") { i += 1 } else if c == UInt8(ascii: "\"") { quoted = false }
            } else {
                switch c {
                case UInt8(ascii: "\""): quoted = true
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return i }
                    depth -= 1
                    if depth == 0 { return i + 1 }
                case UInt8(ascii: ","), 9, 10, 13, 32, UInt8(ascii: ":"): if depth == 0 { return i }
                default: break
                }
            }
            i += 1
            if !quoted, depth == 0, c == UInt8(ascii: "\"") { return i }
        }
        return b.count
    }

    /// The members of the object, or the items of the list, that starts here.
    private func parts(_ start: Int) -> [Part] {
        var all: [Part] = []
        let isObject = b[start] == UInt8(ascii: "{")
        var i = skip(start + 1)
        while i < b.count, b[i] != UInt8(ascii: "}"), b[i] != UInt8(ascii: "]") {
            var part = Part(start: i, value: i..<i)
            if isObject {
                let close = end(i)
                part.key = (try? JSONSerialization.jsonObject(with: Data(b[i..<close]), options: .fragmentsAllowed) as? String) ?? ""
                i = skip(skip(close) + 1)
            }
            part.value = i..<end(i)
            all.append(part)
            i = skip(part.value.upperBound)
            if i < b.count, b[i] == UInt8(ascii: ",") { i = skip(i + 1) }
        }
        return all
    }

    private var root: Int { skip(0) }
    var isEmpty: Bool { parts(root).isEmpty }

    /// Whether every place with a list of hooks is one, and none is there twice.
    var isClean: Bool { (try? events()) != nil }

    private func only(_ key: String, in start: Int, is kind: Unicode.Scalar) throws -> Part? {
        let all = parts(start).filter { $0.key == key }
        guard all.count < 2, all.allSatisfy({ b[$0.value.lowerBound] == UInt8(ascii: kind) }) else { throw Hooks.Trouble.odd }
        return all.first
    }

    private func events() throws -> [Part] {
        guard let hooks = try only("hooks", in: root, is: "{") else { return [] }
        let all = parts(hooks.value.lowerBound)
        guard Set(all.map(\.key)).count == all.count else { throw Hooks.Trouble.odd }
        return all
    }

    /// Puts a group of hooks after those that are there, because Codex counts them.
    mutating func add(_ text: String, to event: String) throws {
        if try only("hooks", in: root, is: "{") == nil { insert(#""hooks": {}"#, into: root, depth: 1) }
        let hooks = try only("hooks", in: root, is: "{")!.value.lowerBound
        if try only(event, in: hooks, is: "[") == nil { insert(#""\#(event)": []"#, into: hooks, depth: 2) }
        insert(text, into: try only(event, in: hooks, is: "[")!.value.lowerBound, depth: 3)
    }

    private mutating func insert(_ text: String, into start: Int, depth: Int) {
        let line = "\n" + String(repeating: "  ", count: depth)
        if let last = parts(start).last {
            b.insert(contentsOf: Array(("," + line + text).utf8), at: last.value.upperBound)
        } else {
            b.replaceSubrange(start + 1..<skip(start + 1), with: Array((line + text + "\n" + String(repeating: "  ", count: depth - 1)).utf8))
        }
    }

    /// Takes out every hook whose command holds these words, and what is empty after that.
    mutating func remove(_ mark: String) throws {
        // From the end, so that the places before stay right.
        for event in try events().reversed() where b[event.value.lowerBound] == UInt8(ascii: "[") {
            let count = parts(event.value.lowerBound).count
            for i in (0..<count).reversed() {
                let group = parts(event.value.lowerBound)[i].value
                guard b[group.lowerBound] == UInt8(ascii: "{"), let hooks = try? only("hooks", in: group.lowerBound, is: "[") else { continue }
                let list = parts(hooks.value.lowerBound)
                let own = list.indices.filter { holds(mark, list[$0].value) }
                if own.isEmpty { continue }
                if own.count == list.count {
                    cut(i, from: event.value.lowerBound)
                } else {
                    for j in own.reversed() { cut(j, from: hooks.value.lowerBound) }
                }
            }
            if count > 0, parts(event.value.lowerBound).isEmpty { try cut(event.key) }
        }
    }

    private mutating func cut(_ event: String) throws {
        guard let hooks = try only("hooks", in: root, is: "{")?.value.lowerBound, let i = parts(hooks).firstIndex(where: { $0.key == event }) else { return }
        cut(i, from: hooks)
        if parts(hooks).isEmpty, let j = parts(root).firstIndex(where: { $0.key == "hooks" }) { cut(j, from: root) }
    }

    private func holds(_ mark: String, _ range: Range<Int>) -> Bool {
        let hook = try? JSONSerialization.jsonObject(with: Data(b[range])) as? [String: Any]
        return (hook?["command"] as? String)?.contains(mark) ?? false
    }

    /// Takes out one part, with the comma that it needed.
    private mutating func cut(_ i: Int, from start: Int) {
        let all = parts(start)
        if i > 0 {
            b.removeSubrange(all[i - 1].value.upperBound..<all[i].value.upperBound)
        } else if all.count > 1 {
            b.removeSubrange(all[0].start..<all[1].start)
        } else {
            b.removeSubrange(start + 1..<skip(all[0].value.upperBound))
        }
    }
}
