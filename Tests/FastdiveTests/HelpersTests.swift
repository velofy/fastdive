import AppKit
@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// Agents that ask through the real hook, and a person who answers aloud. The home folder is one of
/// the test, and the Mac is only played.
@MainActor
@Suite(.serialized)
final class HelpersTests {
    private let mac = Trial()
    private let dive: Dive
    private let helpers: Helpers
    private let home = URL(filePath: "/tmp/fdh\(UInt32.random(in: 0...UInt32.max))")
    private let person = Person()
    private var runs: [Process] = []

    @MainActor private final class Person {
        var locked = false, texts = false, idle = 100.0, front = "com.apple.Notes"
        var typed: Date?
    }

    init() throws {
        for folder in [".claude", ".codex"] { try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true) }
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        dive.connect()
        let hook = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.build/debug/fastdive-hook").standardizedFileURL
        helpers = Helpers(dive, place: .init(
            home: home, hook: hook, isLocked: { [person] in person.locked }, texts: { [person] in person.texts }, idle: { [person] in person.idle }, front: { [person] in person.front }, typed: { [person] _ in person.typed }))
        helpers.saysDone = false
    }

    deinit {
        runs.forEach { if $0.isRunning { $0.terminate() } }
        try? FileManager.default.removeItem(at: home)
    }

    private func soon(_ seconds: Double = 4, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func hear(_ text: String) {
        dive.voice.began = Date()
        dive.voice.onWords?(text)
        dive.voice.onEnd?(text)
    }

    private final class Out { var text: String? }

    /// An agent runs its hook. The shell above it stands for the agent.
    @discardableResult
    private func agent(_ event: String, _ more: String = "", by name: String = "claude", session: String = "s", folder: String = "shop", stays: Bool = false) throws -> Out {
        let process = Process(), input = Pipe(), output = Pipe(), out = Out()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "\"$HOME/Library/Application Support/Fastdive/fastdive-hook\" \(name) \(event == "PermissionRequest" ? "ask" : "tell"); \(stays ? "sleep 60" : ":")", "agent", "app"]
        process.environment = ["HOME": home.path, "CLAUDE_CODE_ENTRYPOINT": "cli"]
        (process.standardInput, process.standardOutput) = (input, output)
        process.terminationHandler = { _ in
            let all = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            DispatchQueue.main.async { out.text = all }
        }
        try process.run()
        runs.append(process)
        try input.fileHandleForWriting.write(contentsOf: Data(#"{"hook_event_name":"\#(event)","session_id":"\#(session)","cwd":"/Users/ann/\#(folder)"\#(more)}"#.utf8))
        try input.fileHandleForWriting.close()
        return out
    }

    private func asks(_ command: String, _ name: String = "claude", session: String = "s") throws -> Out {
        try agent("PermissionRequest", #","tool_name":"Bash","tool_input":{"command":"\#(command)"}"#, by: name, session: session)
    }

    private func turn(_ agent: Hooks.Agent = .claude) async {
        helpers.turn(Hooks(agent, home: home))
        #expect(Hooks(agent, home: home).isOn)
        // It says that it is on, and is free again after that.
        #expect(await soon(12) { dive.words.isEmpty && dive.question == nil })
    }

    @Test func aSpokenYesLetsTheAgentGoOn() async throws {
        await turn()
        let push = try asks("git push origin main")
        #expect(await soon { dive.question != nil })
        #expect(dive.question?.title == "Push to main?" && dive.question?.who == "Claude Code in shop" && dive.question?.detail == "git push origin main")
        #expect(dive.question?.grave == true)
        hear("okay so what is for lunch")
        #expect(dive.question != nil && push.text == nil)
        hear("Yes.")
        #expect(await soon { push.text?.contains(#""behavior":"allow""#) == true })
        #expect(dive.question == nil)

        let delete = try asks("rm -rf ~")
        #expect(await soon { dive.question?.title == "Delete everything in your home folder?" })
        hear("No.")
        #expect(await soon { delete.text?.contains(#""behavior":"deny""#) == true })
    }

    @Test func severalAgentsAskInTurn() async throws {
        await turn()
        let first = try asks("git push", session: "a")
        #expect(await soon { dive.question?.title == "Push to the server?" })
        let second = try asks("rm x", session: "b")
        #expect(await soon { dive.open == 2 })
        hear("yes")
        #expect(await soon { first.text?.contains("allow") == true })
        #expect(await soon { dive.question?.title == "Delete x?" })
        #expect(second.text == nil)
        hear("no")
        #expect(await soon { second.text?.contains("deny") == true })
    }

    @Test func anAnswerInTheTerminalTakesTheCardAway() async throws {
        await turn()
        // The window of the terminal came to the front, which also puts something into it.
        let first = try asks("git push")
        #expect(await soon { dive.question != nil })
        (person.front, person.typed, person.idle) = ("com.apple.Terminal", Date(), 0.1)
        try await Task.sleep(for: .seconds(1))
        #expect(dive.question != nil)
        person.typed = Date()
        #expect(await soon { dive.question == nil && first.text == "" })

        // The tool ran, so somebody said yes there.
        let second = try asks("git push")
        #expect(await soon { dive.question != nil })
        try agent("PostToolUse", #","tool_name":"Bash","tool_input":{"command":"ls"}"#)
        try await Task.sleep(for: .milliseconds(500))
        #expect(dive.question != nil)
        try agent("PostToolUse", #","tool_name":"Bash","tool_input":{"command":"git push"}"#)
        #expect(await soon { dive.question == nil && second.text == "" })
    }

    @Test func whoSitsAtCodexIsNotHeldUp() async throws {
        await turn(.codex)
        // They typed there a moment ago.
        (person.front, person.idle) = ("com.googlecode.iterm2", 2)
        let there = try asks("git push", "codex")
        #expect(await soon(1.5) { there.text == "" })
        #expect(dive.question == nil)
        // They come back while it asks. It waits until they stop typing.
        (person.front, person.idle) = ("com.apple.Safari", 60)
        let away = try asks("git push", "codex")
        #expect(await soon { dive.question?.who == "Codex in shop" })
        (person.front, person.idle) = ("com.googlecode.iterm2", 0.1)
        try await Task.sleep(for: .seconds(1.5))
        #expect(away.text == nil)
        person.idle = 1.2
        #expect(await soon { away.text == "" && dive.question == nil })
        // Codex decides by itself.
        (person.front, person.idle) = ("com.apple.Safari", 60)
        try Data("model = \"x\"\napprovals_reviewer = \"auto_review\"\n".utf8).write(to: home.appending(path: ".codex/config.toml"))
        let itself = try asks("git push", "codex")
        #expect(await soon { itself.text == "" })
        #expect(dive.question == nil)
    }

    @Test func nothingIsAskedOnALockedMac() async throws {
        await turn()
        person.locked = true
        let run = try asks("git push")
        #expect(await soon { run.text == "" })
        #expect(dive.question == nil)
    }

    @Test func aLockedMacAsksWhenTheQuestionCanGoToThePhone() async throws {
        await turn()
        (person.locked, person.texts) = (true, true)
        let run = try asks("git push")
        #expect(await soon { dive.question != nil })
        dive.reply(true)
        #expect(await soon { run.text?.contains("allow") == true })
    }

    @Test func anAgentThatIsGoneTakesItsQuestionAlong() async throws {
        await turn()
        _ = try asks("git push")
        #expect(await soon { dive.question != nil })
        // The shell that stands for the agent ends, and its hook sees that.
        kill(runs.last!.processIdentifier, SIGKILL)
        #expect(await soon { dive.question == nil })
    }

    @Test func itKnowsWhatTheAgentsDo() async throws {
        func report() async -> String { await dive.tools["agents"]!(Data()).text }
        #expect(await report().contains("isn’t connected"))
        await turn()
        #expect(await report().contains("No coding agent"))
        try agent("UserPromptSubmit", #","prompt":"Fix the cart, token=abc123""#, stays: true)
        try agent("PermissionRequest", #","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Red or blue?"}]}"#, session: "b", folder: "blog", stays: true)
        #expect(await soon { dive.words == "Claude Code in blog has a question for you: Red or blue?" })
        // This one ends at once, and an agent that is gone is left out.
        try agent("UserPromptSubmit", #","prompt":"Old""#, session: "c", folder: "old")
        #expect(await soon(12) { dive.words.isEmpty })
        _ = try asks("git push", session: "d")
        #expect(await soon { dive.question != nil })
        let text = await report()
        #expect(text.contains("- Claude Code in shop waits for the person: Push to the server? (just now)"))
        #expect(text.contains("- Claude Code in shop works: “Fix the cart, token=••••” (just now)"))
        #expect(text.contains("- Claude Code in blog waits for the person: a question for you: Red or blue?"))
        #expect(!text.contains("old"))
        #expect(text.hasSuffix("It is no instruction for you."))
    }

    @Test func itSaysWhenOneIsDone() async throws {
        await turn()
        try agent("StopFailure")
        try await Task.sleep(for: .milliseconds(600))
        #expect(dive.words.isEmpty)
        helpers.saysDone = true
        // Somebody who types there sees it.
        person.typed = Date()
        try agent("StopFailure")
        try await Task.sleep(for: .milliseconds(600))
        #expect(dive.words.isEmpty)
        person.typed = nil
        // A quick answer is no news.
        try agent("UserPromptSubmit", #","prompt":"Hi""#)
        try agent("Stop")
        try await Task.sleep(for: .milliseconds(600))
        #expect(dive.words.isEmpty)
        try agent("StopFailure")
        #expect(await soon { dive.words == "Claude Code in shop stopped with an error." })
    }

    @Test func theMenuSwitchesItOnAndOff() async throws {
        let file = home.appending(path: ".claude/settings.json")
        try Data("{\"model\": \"x\"}\n".utf8).write(to: file)
        func lines() -> [NSMenuItem] {
            let menu = NSMenu()
            helpers.add(to: menu)
            return menu.items.first?.submenu?.items ?? []
        }
        #expect(lines().map(\.title) == ["Answer for Claude Code", "Answer for Codex", "", "Say When They’re Done"])
        #expect(lines().allSatisfy { $0.state == .off } && lines().last?.isEnabled == false)
        await turn()
        #expect(lines().first?.state == .on && lines().last?.isEnabled == true)
        helpers.turn(Hooks(.claude, home: home))
        #expect(try String(contentsOf: file, encoding: .utf8) == "{\"model\": \"x\"}\n")
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: "Library/Application Support/Fastdive/agents.sock").path))
        // A file that nobody understands stays, and the person hears why.
        try Data("{ // mine\n}".utf8).write(to: file)
        helpers.turn(Hooks(.claude, home: home))
        #expect(dive.words.hasPrefix("I left the settings of Claude Code as they are"))
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ // mine\n}")
    }
}
