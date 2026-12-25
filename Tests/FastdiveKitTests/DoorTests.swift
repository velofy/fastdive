import Darwin
import FastdiveKit
import Foundation
import Testing

/// The real hook, run the way an agent runs it, against a socket in a folder of its own.
@MainActor
@Suite(.serialized)
struct DoorTests {
    private let house: House
    private let hooks: Hooks
    private let door: Door
    private let seen = Seen()

    @MainActor private final class Seen {
        var visits: [Visit] = []
        var gone = 0
    }

    init() throws {
        house = try House()
        hooks = Hooks(.claude, home: house.home)
        try hooks.link(to: House.hook)
        door = Door(folder: hooks.folder)
        door.onVisit = { [seen] visit in
            seen.visits.append(visit)
            visit.onGone = { seen.gone += 1 }
        }
    }

    private static func ask(_ command: String, session: String = "s", more: String = "") -> Data {
        let all: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": session, "cwd": "/Users/ann/shop", "tool_name": "Bash", "tool_input": ["command": command, "more": more]]
        return try! JSONSerialization.data(withJSONObject: all)
    }

    /// What an agent has running.
    @MainActor private final class Run {
        let process = Process()
        private(set) var out: String?
        private let pipe = Pipe()

        init(_ path: String, _ arguments: [String], _ input: Data, _ environment: [String: String]) throws {
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            process.environment = environment
            let write = Pipe()
            (process.standardInput, process.standardOutput) = (write, pipe)
            fcntl(write.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
            DispatchQueue.global().async { [process, pipe] in
                try? write.fileHandleForWriting.write(contentsOf: input)
                try? write.fileHandleForWriting.close()
                let all = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let ok = process.terminationStatus == 0 && process.terminationReason == .exit
                DispatchQueue.main.async { MainActor.assumeIsolated { self.out = ok ? String(decoding: all, as: UTF8.self) : "failed" } }
            }
        }
    }

    private func hook(_ kind: String, _ input: Data, from: String = "cli") throws -> Run {
        try Run(hooks.folder.appending(path: "fastdive-hook").path, ["claude", kind], input, ["CLAUDE_CODE_ENTRYPOINT": from])
    }

    private func soon(_ seconds: Double = 5, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private static func decision(_ run: Run) -> String? {
        let all = try? JSONSerialization.jsonObject(with: Data((run.out ?? "").utf8)) as? [String: [String: Any]]
        guard all?["hookSpecificOutput"]?["hookEventName"] as? String == "PermissionRequest" else { return nil }
        return (all?["hookSpecificOutput"]?["decision"] as? [String: String])?["behavior"]
    }

    @Test(arguments: [true, false]) func anAnswerReachesTheAgent(_ yes: Bool) async throws {
        #expect(door.open())
        let run = try hook("ask", Self.ask("git push origin main"))
        #expect(await soon { seen.visits.count == 1 })
        // Somebody takes their time.
        try await Task.sleep(for: .seconds(2))
        #expect(run.out == nil)
        #expect(seen.visits.first?.told.title == "Push to main?")
        #expect(seen.visits.first?.pid == getpid())
        seen.visits.first?.answer(yes)
        #expect(await soon { run.out != nil })
        #expect(Self.decision(run) == (yes ? "allow" : "deny"))
        #expect(seen.gone == 0)
    }

    @Test func withoutFastdiveTheAgentAsksByItself() async throws {
        let run = try hook("ask", Self.ask("ls"))
        #expect(await soon(1) { run.out == "" })
        // A socket that nobody serves any more.
        #expect(door.open())
        let file = hooks.folder.appending(path: "agents.sock").path
        #expect(link(file, file + "2") == 0)
        door.close()
        #expect(rename(file + "2", file) == 0)
        let late = try hook("ask", Self.ask("ls"))
        #expect(await soon(1) { late.out == "" })
    }

    @Test func noAnswerIsNoAnswer() async throws {
        #expect(door.open())
        let run = try hook("ask", Self.ask("ls"))
        #expect(await soon { seen.visits.count == 1 })
        seen.visits.first?.answer(nil)
        #expect(await soon { run.out == "" })
        // A late yes goes nowhere.
        seen.visits.first?.answer(true)
    }

    @Test func aHookThatIsKilledTakesItsQuestionAlong() async throws {
        #expect(door.open())
        let run = try hook("ask", Self.ask("ls"))
        #expect(await soon { seen.visits.count == 1 })
        run.process.terminate()
        #expect(await soon { run.out == "" && seen.gone == 1 })
        let hard = try hook("ask", Self.ask("ls"))
        #expect(await soon { seen.visits.count == 2 })
        kill(hard.process.processIdentifier, SIGKILL)
        #expect(await soon { seen.gone == 2 })
        seen.visits.forEach { $0.answer(true) }
    }

    @Test func twoAgentsGetTheirOwnAnswers() async throws {
        #expect(door.open())
        let first = try hook("ask", Self.ask("git push", session: "a")), second = try hook("ask", Self.ask("rm x", session: "b"))
        #expect(await soon { seen.visits.count == 2 })
        seen.visits.first { $0.told.session == "b" }?.answer(false)
        #expect(await soon { second.out != nil })
        #expect(Self.decision(second) == "deny" && first.out == nil)
        seen.visits.first { $0.told.session == "a" }?.answer(true)
        #expect(await soon { Self.decision(first) == "allow" })
    }

    @Test func brokenAndForeignInputGetsNothing() async throws {
        #expect(door.open())
        for bad in ["", "{", "null", "[1]", #"{"hook_event_name":"PermissionRequest"}"#, String(repeating: "[", count: 100_000), "\u{0}\u{1}"] {
            let run = try hook("ask", Data(bad.utf8))
            #expect(await soon { run.out == "" }, "\(bad.prefix(20))")
        }
        let bytes = try hook("ask", Data([0xff, 0xfe, 0x7b]))
        #expect(await soon { bytes.out == "" })
        // In a script a yes would allow more than the agent does by itself.
        for from in ["sdk-cli", "", "cli 1 2"] {
            let run = try hook("ask", Self.ask("ls"), from: from)
            #expect(await soon { run.out == "" })
        }
        #expect(seen.visits.isEmpty)
    }

    @Test func aVeryLargeInputIsReadOrLetGo() async throws {
        #expect(door.open())
        let large = try hook("ask", Self.ask("git push", more: String(repeating: "a\n", count: 2_000_000)))
        #expect(await soon(20) { seen.visits.count == 1 })
        seen.visits.first?.answer(true)
        #expect(await soon { Self.decision(large) == "allow" })
        let huge = try hook("ask", Self.ask("git push", more: String(repeating: "a", count: 20_000_000)))
        #expect(await soon(20) { huge.out == "" })
        #expect(seen.visits.count == 1)
    }

    @Test func tellingDoesNotHoldUpTheAgent() async throws {
        #expect(door.open())
        let run = try hook("tell", Data(#"{"hook_event_name":"Stop","session_id":"s","cwd":"/a/shop"}"#.utf8))
        #expect(await soon { run.out == "" && seen.visits.first?.told.kind == "done" })
        // A question by the wrong name is never answered.
        let wrong = try hook("tell", Self.ask("ls"))
        #expect(await soon { wrong.out == "" && seen.visits.count == 2 })
        seen.visits.last?.answer(true)
    }

    /// Somebody else sits at the socket and says something that is not quite a yes.
    @Test(arguments: ["allow", "allow ", "ALLOW\n", "deny", "allow\nx", "yes\n", "{\"behavior\":\"allow\"}\n", ""])
    func onlyAWholeWordCounts(_ word: String) async throws {
        try FileManager.default.createDirectory(at: hooks.folder, withIntermediateDirectories: true)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = hooks.folder.appending(path: "agents.sock").path
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        #expect(withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0)
        #expect(listen(fd, 1) == 0)
        let run = try hook("ask", Self.ask("ls"))
        DispatchQueue.global().async {
            let new = accept(fd, nil, nil)
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = read(new, &buffer, buffer.count)
            _ = word.withCString { write(new, $0, strlen($0)) }
            close(new)
        }
        #expect(await soon { run.out == "" })
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/opt/homebrew/bin/fish"]) func theLineInTheSettingsWorks(_ shell: String) async throws {
        guard FileManager.default.isExecutableFile(atPath: shell) else { return }
        #expect(door.open())
        try house.write("{}")
        try hooks.switchOn()
        let all = try JSONSerialization.jsonObject(with: Data(house.read()!.utf8)) as? [String: [String: [[String: Any]]]]
        let line = try #require((all?["hooks"]?["PermissionRequest"]?.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String)
        let environment = ["HOME": house.home.path, "CLAUDE_CODE_ENTRYPOINT": "cli"]
        let run = try Run(shell, ["-c", line], Self.ask("ls"), environment)
        #expect(await soon { seen.visits.count == 1 })
        // The shell became the hook, so the agent stands right above it.
        #expect(seen.visits.first?.pid == getpid())
        seen.visits.first?.answer(true)
        #expect(await soon { Self.decision(run) == "allow" })
        // The app was thrown away, and only the link is left.
        try hooks.link(to: URL(filePath: "/nowhere/fastdive-hook"))
        let gone = try Run(shell, ["-c", line], Self.ask("ls"), environment)
        #expect(await soon { gone.out == "" })
        #expect(seen.visits.count == 1)
    }

    @Test func aCodexScriptIsNotAsked() async throws {
        #expect(door.open())
        let path = hooks.folder.appending(path: "fastdive-hook").path
        // The shell stays above the hook here, and its words are those of the agent.
        let script = try Run("/bin/sh", ["-c", "\"$0\" codex ask; :", path, "exec", "do it"], Self.ask("ls"), [:])
        #expect(await soon { script.out == "" })
        #expect(seen.visits.isEmpty)
        let person = try Run("/bin/sh", ["-c", "\"$0\" codex ask; :", path, "app-server"], Self.ask("ls"), [:])
        #expect(await soon { seen.visits.count == 1 })
        #expect(seen.visits.first?.told.who == "Codex in shop")
        seen.visits.first?.answer(false)
        #expect(await soon { Self.decision(person) == "deny" })
    }

    @Test func onlyThePersonCanReachIt() async throws {
        #expect(door.open())
        let folder = try FileManager.default.attributesOfItem(atPath: hooks.folder.path)[.posixPermissions] as? Int
        let file = try FileManager.default.attributesOfItem(atPath: hooks.folder.appending(path: "agents.sock").path)[.posixPermissions] as? Int
        #expect(folder == 0o700 && file == 0o600)
        door.close()
        #expect(!FileManager.default.fileExists(atPath: hooks.folder.appending(path: "agents.sock").path))
    }
}
