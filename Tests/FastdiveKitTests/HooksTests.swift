import Darwin
import FastdiveKit
import Foundation
import Testing

/// A home folder that is only for one test. Its path is short, because a socket has to fit in it.
final class House {
    let home = URL(filePath: "/tmp/fd \(String(UInt32.random(in: 0...UInt32.max), radix: 36)) $x'")
    /// The hook as it was built with these tests.
    static let hook = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.build/debug/fastdive-hook").standardizedFileURL

    init() throws { try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: home) }

    func path(_ agent: Hooks.Agent) -> URL { home.appending(path: agent == .claude ? ".claude/settings.json" : ".codex/hooks.json") }

    func write(_ text: String, _ agent: Hooks.Agent = .claude) throws {
        try FileManager.default.createDirectory(at: path(agent).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: path(agent))
    }

    func read(_ agent: Hooks.Agent = .claude) -> String? { try? String(contentsOf: path(agent), encoding: .utf8) }
}

struct HooksTests {
    private let house: House
    private let hooks: Hooks

    init() throws {
        house = try House()
        hooks = Hooks(.claude, home: house.home)
    }

    private func groups(_ event: String, _ agent: Hooks.Agent = .claude) throws -> [[String: Any]] {
        let all = try JSONSerialization.jsonObject(with: Data((house.read(agent) ?? "").utf8)) as? [String: Any]
        return (all?["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    private func command(_ group: [String: Any]?) -> String { ((group?["hooks"] as? [[String: Any]])?.first?["command"] as? String) ?? "" }

    @Test(arguments: [
        "{}\n", "{ }", #"{"model":"x"}"#, "{\n\t\"model\": \"x\",\n\t\"a\": [1, 2,\n 3]\n}\n",
        #"{"z": "\"hooks\": {", "a\\": {"hooks": [1]}, "n": 1.50, "u": "\u00e9é", "c": ",}", "d": "\\"}"#,
        #"{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]}, "env": {"A": "b"}}"#,
        #"{"hooks":{"PermissionRequest":[{"matcher":"Bash","hooks":[{"type":"command","command":"x"}]}],"New":[]}}"#,
    ])
    func offTakesOutExactlyWhatOnPutIn(_ text: String) throws {
        try house.write(text)
        #expect(!hooks.isOn)
        try hooks.switchOn()
        #expect(hooks.isOn)
        #expect(command(try groups("PermissionRequest").last).hasSuffix("claude ask"))
        let once = house.read()
        try hooks.switchOn()
        #expect(house.read() == once)
        try hooks.switchOff()
        #expect(!hooks.isOn)
        #expect(house.read()?.filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace })
        if text != "{ }" { #expect(house.read() == text) }
    }

    @Test func otherHooksStayAndStayFirst() throws {
        try house.write(#"{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]}}"#)
        try hooks.switchOn()
        #expect(try groups("Stop").map(command).first == "say done")
        #expect(try groups("Stop").count == 2)
        // The person changed the file since, and put a hook of their own beside ours.
        let own = house.read()!.replacingOccurrences(of: #""timeout": 900 }"#, with: #""timeout": 900 }, { "type": "command", "command": "mine" }"#)
        try house.write(own.replacingOccurrences(of: #"{"hooks""#, with: #"{"model": "x", "hooks""#))
        try hooks.switchOff()
        #expect(try groups("PermissionRequest").map(command) == ["mine"])
        #expect(try groups("Stop").map(command) == ["say done"])
        #expect(house.read()!.hasPrefix(#"{"model": "x""#))
    }

    @Test(arguments: [
        "{", "[]", "// mine\n{}", #"{"a": 1,}"#, #"{"hooks": []}"#, #"{"hooks": {"Stop": {}}}"#, #"{"hooks": {}, "hooks": {}}"#,
        #"{"hooks": {"Stop": [], "Stop": []}}"#, #"{"hooks": {}, "h\u006foks": {}}"#, "\u{feff}{}", "\"x\"", #"{"a": [",\"]", 1 , ]}"#,
    ])
    func aFileThatItDoesNotUnderstandStays(_ text: String) throws {
        try house.write(text)
        #expect(throws: (any Error).self) { try hooks.switchOn() }
        #expect(try Data(contentsOf: house.path(.claude)) == Data(text.utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: house.path(.claude).deletingLastPathComponent().path) == ["settings.json"])
    }

    @Test func aFileOfItsOwnGoesAgain() throws {
        #expect(!hooks.isThere)
        try FileManager.default.createDirectory(at: house.home.appending(path: ".claude"), withIntermediateDirectories: true)
        #expect(hooks.isThere && !hooks.isOn)
        try hooks.switchOff()
        #expect(house.read() == nil)
        try hooks.switchOn()
        #expect(try groups("PermissionRequest").count == 1)
        try hooks.switchOff()
        #expect(house.read() == nil)
    }

    @Test func theRealFileBehindALinkChanges() throws {
        let real = house.home.appending(path: "dots.json")
        try Data("{\"a\": 1}".utf8).write(to: real)
        chmod(real.path, 0o640)
        try FileManager.default.createDirectory(at: house.home.appending(path: ".claude"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: house.path(.claude).path, withDestinationPath: "../dots.json")
        try hooks.switchOn()
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: house.path(.claude).path) == "../dots.json")
        #expect(try String(contentsOf: real, encoding: .utf8).contains("fastdive-hook"))
        #expect(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o640)
        let copy = hooks.folder.appending(path: "claude-settings.json.before")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "{\"a\": 1}")
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int == 0o600)
        try hooks.switchOff()
        #expect(try String(contentsOf: real, encoding: .utf8) == "{\"a\": 1}")
    }

    @Test func aFileThatIsKeptByOthersStays() throws {
        try house.write("{}")
        chmod(house.path(.claude).path, 0o444)
        #expect(throws: Hooks.Trouble.locked) { try hooks.switchOn() }
        #expect(house.read() == "{}")
    }

    @Test func codexKeepsItsOwnPlaces() throws {
        let codex = Hooks(.codex, home: house.home)
        try house.write(#"{"hooks": {"PermissionRequest": [{"hooks": [{"type": "command", "command": "x"}]}]}}"#, .codex)
        try codex.switchOn()
        let all = try groups("PermissionRequest", .codex)
        #expect(all.map(command).first == "x" && command(all.last).hasSuffix("codex ask"))
        #expect(try groups("PostToolUse", .codex).isEmpty)
        #expect(house.read(.claude) == nil)
    }
}
