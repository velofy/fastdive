import Foundation

/// Codex for a job. Pages can hold words that try to give it orders, so it is shut in twice.
///
/// Codex itself is told that it has no place to work in: then it has no commands, no files and no
/// pictures, only the web search, and that runs at OpenAI and not on this Mac. And because a setting
/// can change its name in the next version, macOS holds the whole program in a box of its own. Even
/// a Codex that may do everything can't start another program there, read what belongs to the
/// person, or write anywhere but in an empty folder that goes away with it.
///
/// So it can't write its document either. It says it, and `Work` writes it down.
struct Box {
    /// The empty folder.
    let room: URL
    /// Where Codex keeps its sign-in.
    let home: URL
    private let program: URL
    /// A Codex that is only played in a test needs its shell too, and the folder that it is in.
    var programs: [String] = []
    var folders: [String] = []

    init(program: URL, home: URL = Box.home) {
        (self.program, self.home) = (Self.real(program), Self.real(home))
        room = Self.real(FileManager.default.temporaryDirectory).appending(path: "fastdive-job-\(UUID().uuidString)")
    }

    static var home: URL {
        let own = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) }
        return own ?? URL(filePath: NSHomeDirectory()).appending(path: ".codex")
    }

    /// The place itself, behind every link. macOS compares that one, and Foundation leaves /private
    /// out of it.
    static func real(_ file: URL) -> URL {
        guard let path = realpath(file.path, nil) else { return file }
        defer { free(path) }
        return URL(filePath: String(cString: path))
    }

    /// Why this Codex can't do jobs, or nil.
    static func obstacle(_ path: String, home: URL = Box.home) -> String? {
        if program(behind: path) == nil { return "Codex is installed in a way that Fastdive can’t shut in for a job. “\(Codex.install)” helps." }
        // The box has no way to the keychain, and Codex can keep its sign-in there.
        if !FileManager.default.fileExists(atPath: home.appending(path: "auth.json").path) { return "Codex keeps its sign-in where a job can’t use it." }
        // macOS holds the rest, but it can't tell one address on the web from another.
        if !settings(for: path).contains(search) { return "This Codex is newer than Fastdive knows, so it can’t do jobs yet." }
        return nil
    }

    /// The real program. What npm installs is a script that looks for it, and a script needs Node.
    static func program(behind path: String) -> URL? {
        let file = real(URL(filePath: path))
        if isProgram(file) { return file }
        #if arch(arm64)
        let (package, kind) = ("codex-darwin-arm64", "aarch64-apple-darwin")
        #else
        let (package, kind) = ("codex-darwin-x64", "x86_64-apple-darwin")
        #endif
        let root = file.deletingLastPathComponent().deletingLastPathComponent()
        return [root.appending(path: "node_modules/@openai/\(package)"), root.deletingLastPathComponent().appending(path: package), root]
            .map { real($0.appending(path: "vendor/\(kind)/bin/codex")) }.first(where: isProgram)
    }

    private static func isProgram(_ file: URL) -> Bool {
        guard let open = try? FileHandle(forReadingFrom: file), let head = try? open.read(upToCount: 4) else { return false }
        return [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]].contains(Array(head))
    }

    // MARK: The start

    /// Makes the room and answers with what starts Codex in it, for /bin/sh. The task goes in through
    /// a file, because everybody on this Mac can see the words that a program is started with.
    func open(prompt: String, task: String) throws -> [String] {
        Self.sweep()
        try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try prompt.write(to: room.appending(path: "prompt"), atomically: true, encoding: .utf8)
        try task.write(to: room.appending(path: "task"), atomically: true, encoding: .utf8)
        // Nothing of the app's own environment comes along, such as a key that would be used instead.
        let environment = [
            "HOME=\(room.path)", "TMPDIR=\(room.path)", "PATH=/usr/bin:/bin", "TERM=dumb", "RUST_LOG=off",
            "CODEX_HOME=\(home.path)", "CODEX_EXEC_SERVER_URL=none",
        ]
        let places = ["PROGRAM": program.path, "HOST": program.deletingLastPathComponent().appending(path: "codex-code-mode-host").path, "PACK": pack.path, "ROOM": room.path, "CODEX": home.path, "HOME": Self.real(URL(filePath: NSHomeDirectory())).path]
        return ["-c", "cd \"$0\" && exec /usr/bin/env -i \"$@\" < task", room.path] + environment
            + ["/usr/bin/sandbox-exec"] + places.sorted { $0.key < $1.key }.flatMap { ["-D", "\($0)=\($1)"] } + ["-p", rules, program.path] + arguments
    }

    /// The box is empty again. A program that was just stopped can still write its last lines.
    func close() {
        try? FileManager.default.removeItem(at: room)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [room] in try? FileManager.default.removeItem(at: room) }
    }

    /// Clears away what an app that was killed had to leave.
    private static func sweep() {
        let files = FileManager.default, all = try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])
        for room in all ?? [] where room.lastPathComponent.hasPrefix("fastdive-job-") {
            let last = try? room.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let last, last < Date() - 86400 { try? files.removeItem(at: room) }
        }
    }

    /// The folder of the version, if it has one: the program finds its other half through that.
    private var pack: URL {
        let above = program.deletingLastPathComponent().deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: above.appending(path: "codex-package.json").path) ? above : program
    }

    // MARK: Codex's own fence

    /// Nothing of the person's is loaded: no settings, rules, servers, hooks, plugins, skills or
    /// notes, and no program that wants to be told. Nothing is saved. The switches are from
    /// https://learn.chatgpt.com/docs/config-file/config-reference
    private static let own: [String] = {
        let off = ["apps", "plugins", "remote_plugin", "hooks", "shell_tool", "unified_exec", "view_image", "goals", "image_generation", "memories", "browser_use", "computer_use", "skill_mcp_dependency_install", "sleep_tool"]
        return off.map { "features.\($0)=false" } + [
            "agents.enabled=false",
            search,
            "approval_policy=\"never\"",
            "default_permissions=\"job\"", "permissions.job.filesystem={\":minimal\"=\"read\"}",
            "notify=[]",
            "project_doc_max_bytes=0",
            "skills.include_instructions=false", "skills.bundled.enabled=false",
            "include_permissions_instructions=false", "include_apps_instructions=false", "include_collaboration_mode_instructions=false",
            "history.persistence=\"none\"", "analytics.enabled=false",
            "model_instructions_file=\"prompt\"", "sqlite_home=\".\"", "log_dir=\".\"",
            "model_reasoning_effort=\"medium\"",
        ]
    }()

    /// It opens an address only if the search of OpenAI knows it. So a page can't have words of the
    /// person carried off in an address that it makes up.
    private static let search = "web_search=\"indexed\""

    /// Those that this Codex knows, because a new one does not start with a name that it does not
    /// know. The first time takes a moment, so `obstacle` asks before a job begins.
    private static func settings(for path: String) -> [String] {
        program(behind: path).map { Codex.known(own, to: path, $0.path) } ?? own
    }

    private var arguments: [String] {
        ["exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check"]
            + Self.settings(for: program.path).flatMap { ["-c", $0] } + ["-"]
    }

    // MARK: The box of macOS

    /// The last rule that fits is the one that counts. Codex renews its sign-in now and then, and
    /// writes it beside the old one first. If it could not, the person would be signed out. Next to
    /// that it writes nothing: a folder that it moved there could hold orders for the person's own Codex.
    private var rules: String {
        let own = "(kept \"(\\\\.?auth[^/]*|installation_id|models_cache[^/]*|version\\\\.json)\")"
        return """
        (version 1)
        (allow default)
        (define (kept names) (regex (string-append "^" (regex-quote (param "CODEX")) "/" names "$")))

        (deny process-exec*)
        (allow process-exec* (literal (param "PROGRAM")) (literal (param "HOST"))\(programs.map { " (literal \"\($0)\")" }.joined()))
        \(Codex.alone)

        (deny network*)
        (allow network-outbound (remote tcp "*:443") (literal "/private/var/run/mDNSResponder"))
        (deny network-outbound (remote ip "localhost:*"))

        (deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/opt") (subpath "/usr/local") (subpath "/private/tmp") (subpath "/private/var/tmp") (subpath "/private/var/folders") (subpath (param "HOME")))
        (allow file-read-data (subpath (param "PACK")) \(own))
        (deny file-write*)
        (allow file-write* (literal "/dev/null") \(own))
        (allow file-read-data file-write* (subpath (param "ROOM"))\(folders.map { " (subpath \"\($0)\")" }.joined()))
        """
    }
}
