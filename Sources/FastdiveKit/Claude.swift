import Foundation

/// The Claude Code CLI on this Mac: where it is, whether it is signed in, and one session.
public enum ClaudeCode {
    public static let install = "curl -fsSL https://claude.ai/install.sh | bash"

    public enum State: Equatable, Sendable { case checking, missing, signedOut, ready }

    /// The usual places first. Asking the login shell costs a moment, so that comes last.
    public static func find() -> String? {
        let home = NSHomeDirectory()
        let places = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                      "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude",
                      "\(home)/.volta/bin/claude"]
        if let found = places.first(where: FileManager.default.isExecutableFile) { return found }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let said = run(shell, ["-lic", "whence -p claude || type -P claude"], timeout: 6).out
        return said.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether the CLI is there and signed in.
    public static func check() -> (state: State, means: String?) {
        guard let path = find() else { return (.missing, nil) }
        let (status, out) = run(path, ["auth", "status"], timeout: 10)
        let json = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any]
        // An old CLI without this command counts as ready: the session itself will tell.
        let signedIn = json?["loggedIn"] as? Bool ?? (status == 0 || json == nil)
        return (signedIn ? .ready : .signedOut, path)
    }

    /// The app's own environment, less what belongs to a Claude Code session that started it.
    static func environment(for path: String, adding more: [String: String] = [:]) -> [String: String] {
        let kept = ["CLAUDE_CONFIG_DIR", "CLAUDE_CODE_OAUTH_TOKEN"]
        var env = ProcessInfo.processInfo.environment.filter { name, _ in
            !name.hasPrefix("CLAUDE") || kept.contains(name) || name.hasPrefix("CLAUDE_CODE_USE_")
        }
        let folder = (path as NSString).deletingLastPathComponent
        env["PATH"] = "\(folder):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["TERM"] = "dumb"
        return env.merging(more) { $1 }
    }

    /// The end of a request that failed because of the model, in words for the person. Its own words
    /// speak of commands to type, and one of them would pass for a problem with the sign-in.
    /// All other lines stay as they came.
    /// https://code.claude.com/docs/en/errors#theres-an-issue-with-the-selected-model
    /// https://code.claude.com/docs/en/errors#claude-code-does-not-support-this-model
    static func plain(_ line: Data) -> Data {
        guard line.range(of: Data(#""is_error":true"#.utf8)) != nil, let end = JSON(line), end["type"].string == "result" else { return line }
        let why = end["result"].string
        if why.contains("issue with the selected model") || why.contains("is not available with the Claude") {
            return end.with("result", "Claude Code does not offer this model to you. Please choose another one.").data
        }
        if why.contains("does not support this model") {
            return end.with("result", "This model needs a newer Claude Code. Please update it, or choose another model.").data
        }
        return line
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String], adding more: [String: String] = [:], errors: Bool = false, timeout: Double) -> (status: Int32, out: String) {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.environment = environment(for: path, adding: more)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = errors ? out as Any : FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, "") }
        let guardian = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: guardian)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guardian.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// One running `claude`, spoken to line by line over its own pipes.
@MainActor
public final class ClaudeSession: Session {
    private let path: String
    private let folder: URL
    /// The model that the person picked. Without one it is the engine's own.
    private let model: String?
    private var process: Process?
    private var input: FileHandle?
    private let writer = DispatchQueue(label: "co.velofy.fastdive.write")
    /// Counts processes, so that the end of an old one is not taken for the end of the new one.
    private var run = 0
    public var onLine: ((Data) -> Void)?
    public var onClose: ((String) -> Void)?

    public init(path: String, folder: URL = FileManager.default.temporaryDirectory, model: String? = nil) {
        (self.path, self.folder, self.model) = (path, folder, model)
        // Writing to a process that just died must not take the app with it.
        signal(SIGPIPE, SIG_IGN)
    }

    public func start(arguments: [String], environment: [String: String]) {
        stop()
        run += 1
        let run = run
        let p = Process()
        let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
        p.executableURL = URL(fileURLWithPath: path)
        var arguments = arguments
        if let model, let i = arguments.firstIndex(of: "--model"), i + 1 < arguments.count { arguments[i + 1] = model }
        p.arguments = arguments
        p.environment = ClaudeCode.environment(for: path, adding: environment)
        p.currentDirectoryURL = folder
        (p.standardInput, p.standardOutput, p.standardError) = (stdin, stdout, stderr)

        let complaint = Complaint(stderr.fileHandleForReading)
        stderr.fileHandleForReading.readabilityHandler = { if !complaint.read() { $0.readabilityHandler = nil } }
        let lines = Lines { [weak self] batch in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == run else { return }
                    batch.forEach { self.onLine?(ClaudeCode.plain($0)) }
                }
            }
        }
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { lines.add(data) }
        }
        p.terminationHandler = { [weak self] _ in
            stderr.fileHandleForReading.readabilityHandler = nil
            // Its last words can still be in the pipe.
            _ = complaint.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.run == run else { return }
                    self.process = nil
                    self.input = nil
                    self.onClose?(complaint.text)
                }
            }
        }
        do {
            try p.run()
            process = p
            input = stdin.fileHandleForWriting
        } catch {
            let why = error.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onClose?(why) } }
        }
    }

    public func send(_ line: Data) {
        guard let input else { return }
        writer.async { try? input.write(contentsOf: line + Data([10])) }
    }

    public func stop() {
        run += 1
        process?.terminate()
        process = nil
        input = nil
    }
}

/// The last words that a process wrote to its error output.
private final class Complaint: @unchecked Sendable {
    private let lock = NSLock()
    private let pipe: FileHandle
    private var data = Data()

    init(_ pipe: FileHandle) {
        self.pipe = pipe
        // Another process can keep the pipe open for longer, and nobody waits for that one.
        _ = fcntl(pipe.fileDescriptor, F_SETFL, O_NONBLOCK)
    }

    /// Takes all that is there by now. The answer is whether more can come.
    func read() -> Bool {
        lock.withLock {
            var part = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = Darwin.read(pipe.fileDescriptor, &part, part.count)
                guard count > 0 else { return count < 0 && [EAGAIN, EINTR].contains(errno) }
                data = (data + part.prefix(count)).suffix(2000)
            }
        }
    }

    var text: String { lock.withLock { String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
}
