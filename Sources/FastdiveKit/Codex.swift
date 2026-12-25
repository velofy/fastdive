import Foundation
import Network
import os

/// The Codex CLI on this Mac: where it is, whether it is signed in, and what it may do here.
///
/// It sees the person's screen, so it gets Fastdive's tools and nothing else. Its settings turn
/// off all that it can do by itself, and macOS holds it to that, also when a new Codex has
/// something that nobody here has heard of: it can start no other program, write nothing but its
/// own sign-in, and read none of the instructions that the person has for writing code.
public enum Codex {
    /// https://learn.chatgpt.com/docs/codex/cli
    public static let install = "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
    /// The line of versions that this was made with. An older one could leave something on.
    static let oldest = [0, 177, 0]

    /// The quick one that is made for looking at a screen comes first.
    /// https://learn.chatgpt.com/docs/models
    static let models = [
        Model("gpt-6.1-terra", "GPT-6.1 Terra"), Model("gpt-6.2-sol", "GPT-6.2 Sol"),
        Model("gpt-6.3-astra", "GPT-6.3 Astra"), Model("gpt-6-luna", "GPT-6 Luna"),
    ]

    /// The usual places first, as for Claude Code.
    static func find() -> String? {
        let home = NSHomeDirectory()
        let places = ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.npm-global/bin/codex", "\(home)/.bun/bin/codex"]
        if let found = places.first(where: { program($0) != nil }) { return found }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let said = ClaudeCode.run(shell, ["-lic", "whence -p codex || type -P codex"], timeout: 6).out
        return said.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && program($0) != nil }
    }

    /// Whether the CLI is there and signed in. One that is too old counts as missing, because the
    /// same command brings a new one.
    /// https://learn.chatgpt.com/docs/auth
    public static func check() -> (state: ClaudeCode.State, means: String?) {
        guard let path = find(), fits(run(path, ["--version"]).out) else { return (.missing, nil) }
        return (!lost() && run(path, ["login", "status"]).status == 0 ? .ready : .signedOut, path)
    }

    /// When the sign-in was written that OpenAI does not take any more. Codex itself still counts
    /// it as one, until the person signs in again.
    private static let refused = OSAllocatedUnfairLock<Date?>(initialState: nil)

    static func lose(home: String = home) {
        let written = written(home)
        refused.withLock { $0 = written }
    }

    static func lost(home: String = home) -> Bool {
        guard let last = refused.withLock({ $0 }) else { return false }
        return last == written(home)
    }

    private static func written(_ home: String) -> Date? {
        whole("\(home)/auth.json").flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
    }

    /// Whether `codex --version` tells of one that is new enough.
    static func fits(_ version: String) -> Bool {
        guard let number = version.split(whereSeparator: \.isWhitespace).last?.split(separator: "-").first else { return false }
        let parts = number.split(separator: ".").compactMap { Int($0) }
        return parts.count == 3 && !parts.lexicographicallyPrecedes(oldest)
    }

    /// All models that this Codex offers to the person's plan. Empty when it does not tell.
    static func offers(_ path: String) async -> [Model] {
        guard let room = await Task.detached(operation: { Room(path, model: nil) }).value else { return [] }
        return await offers(of: AppServer(room))
    }

    @MainActor
    static func offers(of server: AppServer) async -> [Model] {
        defer { server.close() }
        // Closing it answers every question that is still open.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { server.close() }
        server.open()
        var all: [Model] = [], page = JSON.null
        repeat {
            let answer = await withCheckedContinuation { done in
                server.ask("model/list", ["limit": 100, "cursor": page]) { done.resume(returning: $0["result"]) }
            }
            all += answer["data"].items.filter { $0["hidden"].bool != true }.map { one in
                // Some of the names have GPT-6.2-Sol where the pages of OpenAI have GPT-6.2 Sol.
                let name = one["displayName"].string.replacingOccurrences(of: "([0-9])-(?=[A-Z])", with: "$1 ", options: .regularExpression)
                return Model(one["model"].string, name, sees: one["inputModalities"].items.contains { $0.string == "image" })
            }
            page = answer["nextCursor"]
        } while !page.string.isEmpty
        return all
    }

    // MARK: The lock

    /// The file behind this path, when it is the program itself. npm has a script in front of it,
    /// which needs others to run, and the program is in a package next to that.
    static func program(_ path: String) -> String? {
        guard let path = whole(path) else { return nil }
        let package = ((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let own = [("arm64", "aarch64"), ("x64", "x86_64")].map { "codex-darwin-\($0)/vendor/\($1)-apple-darwin/bin/codex" }
        return ([path] + own.map { "\(package)/node_modules/@openai/\($0)" } + own.map { "\(package)/../\($0)" }).compactMap(whole).first {
            guard FileManager.default.isExecutableFile(atPath: $0), let file = FileHandle(forReadingAtPath: $0) else { return false }
            let first = try? file.read(upToCount: 2)
            return first?.count == 2 && first != Data("#!".utf8)
        }
    }

    /// A path without links in it, as macOS compares them.
    private static func whole(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// Where Codex keeps what is the person's.
    static var home: String { whole(Box.home.path) ?? Box.home.path }

    /// macOS has many helpers that do things for a program: they open an app, write its settings, or
    /// press keys. They would do it outside the lock. So it reaches only those that it needs for a
    /// safe connection, for its sign-in, and for the rules that a company has for Codex.
    static let alone = """
        (deny appleevent-send lsopen job-creation signal process-info* user-preference* mach-register mach-lookup)
        (allow signal process-info* (target same-sandbox))
        (deny sysctl-read (sysctl-name-prefix "kern.procargs"))
        (allow user-preference-read (preference-domain "com.openai.codex"))
        (allow mach-lookup \(["com.apple.trustd", "com.apple.trustd.agent", "com.apple.SecurityServer", "com.apple.SystemConfiguration.configd", "com.apple.cfprefsd.agent",
                              "com.apple.cfprefsd.daemon", "com.apple.system.opendirectoryd.libinfo"].map { "(global-name \"\($0)\")" }.joined(separator: " ")))
        """

    /// Starts the program so that it can do no more than it must. The first thing is what to run.
    static func locked(_ program: String, home: String = home, state: String? = nil) -> [String] {
        func list(_ kind: String, _ paths: [String]) -> String {
            paths.map { "(\(kind) \(String(decoding: JSON.text($0).data, as: UTF8.self)))" }.joined(separator: " ")
        }
        // Codex reads AGENTS.md for every thread, and has no setting against it.
        let words = ["AGENTS.md", "AGENTS.override.md", "hooks.json", "skills", "plugins", "memories", "prompts"].map { "\(home)/\($0)" } + ["\(NSHomeDirectory())/.agents"]
        // A sign-in is renewed every few days, into a new file that takes the place of the old one.
        let signIn = Set([home] + [whole("\(home)/auth.json")].compactMap { ($0 as NSString?)?.deletingLastPathComponent }).sorted().flatMap { ["\($0)/auth", "\($0)/.auth-"] }
        let rules = """
        (version 1)
        (allow default)
        (deny process-exec*)
        (allow process-exec* \(list("literal", [program])))
        \(alone)
        (deny file-read* \(list("subpath", words + words.compactMap(whole))))
        (deny file-write*)
        (allow file-write* \(list("subpath", ["/dev", "\(NSHomeDirectory())/Library/Keychains"] + [state].compactMap { $0 })))
        (allow file-write* \(list("prefix", signIn + ["secrets", "installation_id", ".sandbox_migration"].map { "\(home)/\($0)" })))
        """
        return ["/usr/bin/sandbox-exec", "-p", rules, program]
    }

    /// Keys and settings for Codex in the app's own environment are not meant for this.
    private static var quiet: [String: String] {
        let names = ProcessInfo.processInfo.environment.keys.filter { ($0.hasPrefix("CODEX_") && $0 != "CODEX_HOME") || $0.hasPrefix("OPENAI_") || $0 == "RUST_LOG" }
        return Dictionary(uniqueKeysWithValues: names.map { ($0, "") })
    }

    private static func run(_ path: String, _ arguments: [String], errors: Bool = false) -> (status: Int32, out: String) {
        guard let program = program(path) else { return (-1, "") }
        let line = locked(program)
        return ClaudeCode.run(line[0], line.dropFirst() + arguments, adding: quiet, errors: errors, timeout: 10)
    }

    // MARK: Its settings

    /// What Codex can do by itself.
    private static let off = """
    shell_tool unified_exec shell_snapshot apps plugins remote_plugin plugin_sharing hooks memories goals multi_agent multi_agent_v2 \
    image_generation tool_suggest view_image sleep_tool browser_use browser_use_external browser_use_full_cdp_access computer_use \
    in_app_browser skill_mcp_dependency_install workspace_dependencies code_mode_host auth_elicitation tool_call_mcp_elicitation \
    guardian_approval mentions_v2 worktrees
    """.split(separator: " ").map { "features.\($0)=false" }

    /// For this one run. Nothing of it goes into the person's own settings.
    /// https://learn.chatgpt.com/docs/config-file/config-reference
    private static let settings = off + [
        #"web_search="disabled""#, "notify=[]", #"developer_instructions="""#, "project_doc_max_bytes=0",
        "skills.include_instructions=false", "skills.bundled.enabled=false", "include_permissions_instructions=false",
        "include_apps_instructions=false", "include_collaboration_mode_instructions=false", "include_environment_context=false",
        "tools.update_plan.enabled=false", "tools.experimental_request_user_input.enabled=false", "agents.interrupt_message=false",
        #"history.persistence="none""#, "analytics.enabled=false", "feedback.enabled=false", "check_for_update_on_startup=false",
        #"otel.exporter="none""#, #"otel.trace_exporter="none""#, #"otel.metrics_exporter="none""#, "otel.log_user_prompt=false",
        #"model_reasoning_effort="low""#,
    ]

    /// The names that a Codex does not know, for each one that was asked.
    private static let strange = OSAllocatedUnfairLock<[String: Set<String>]>(initialState: [:])

    /// Leaves out what this Codex does not know any more, because since 0.180 it does not start with
    /// such a name. It tells one at a time. What macOS does not let it do stays as it is.
    static func known(_ settings: [String], to path: String, _ program: String) -> [String] {
        func name(_ setting: String) -> String { String(setting.prefix { $0 != "=" }) }
        let date = try? FileManager.default.attributesOfItem(atPath: program)[.modificationDate] as? Date
        // A job has other settings than a talk.
        let one = "\(program) \(date?.timeIntervalSince1970 ?? 0) \(settings.map(name).joined(separator: " "))"
        if let names = strange.withLock({ $0[one] }) { return settings.filter { !names.contains(name($0)) } }
        var (left, names) = (settings, Set<String>())
        while true {
            let told = run(path, ["features", "list"] + left.flatMap { ["-c", $0] }, errors: true).out
            guard let start = told.range(of: "unknown configuration field `")?.upperBound, let end = told[start...].firstIndex(of: "`"),
                  left.contains(where: { name($0) == told[start..<end] }) else { break }
            names.insert(String(told[start..<end]))
            left.removeAll { names.contains(name($0)) }
        }
        strange.withLock { [names] in $0[one] = names }
        return left
    }

    /// Codex's own entry for this model, without the tools that come with it. With them, the model
    /// would write programs that call Fastdive's tools, and could change files.
    private static func entry(_ path: String, _ model: String) -> JSON? {
        func all(_ more: [String]) -> [JSON] { JSON(Data(run(path, ["debug", "models"] + more).out.utf8))?["models"].items ?? [] }
        var known = all(["--bundled"])
        // A model that is newer than this Codex is known only to OpenAI, and asking takes a moment.
        if !known.contains(where: { $0["slug"].string == model }) { known = all([]) + known }
        guard let entry = known.first(where: { $0["slug"].string == model }) ?? known.first else { return nil }
        let own: [(String, JSON)] = [
            ("slug", .text(model)), ("tool_mode", "direct"), ("shell_type", "disabled"), ("apply_patch_tool_type", .null), ("experimental_supported_tools", []),
            ("multi_agent_version", "disabled"), ("supports_search_tool", false), ("model_messages", .null), ("base_instructions", ""),
            ("include_skills_usage_instructions", false), ("include_plugin_usage_instructions", false), ("include_apps_usage_instructions", false),
            ("availability_nux", .null), ("upgrade", .null),
            // One call in each answer. See `wanted`.
            ("supports_parallel_tool_calls", false),
        ]
        return own.reduce(entry) { $0.with($1.0, $1.1) }
    }

    /// What one Codex has for itself: a folder that goes when it ends, and how it is started there.
    struct Room: Sendable {
        let folder: URL
        let line: [String]
        let environment: [String: String]
        /// Where all of these folders are.
        static let all = FileManager.default.temporaryDirectory.appending(path: "fastdive-codex")
        /// An empty folder to be in.
        var empty: URL { folder.appending(path: "empty") }

        init?(_ path: String, model: String?) {
            let files = FileManager.default
            // Those of a Fastdive that ended without a word.
            for name in (try? files.contentsOfDirectory(atPath: Self.all.path)) ?? [] {
                if let owner = name.split(separator: "-").first.flatMap({ pid_t($0) }), kill(owner, 0) != 0 { try? files.removeItem(at: Self.all.appending(path: name)) }
            }
            folder = Self.all.appending(path: "\(getpid())-\(UUID().uuidString)")
            let state = folder.appending(path: "state")
            guard let program = Codex.program(path),
                  (try? files.createDirectory(at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
                  (try? files.createDirectory(at: folder.appending(path: "empty"), withIntermediateDirectories: true)) != nil,
                  let place = Codex.whole(state.path) else { return nil }
            var settings = Codex.settings + ["sqlite_home=\"\(place)\"", "log_dir=\"\(place)\""]
            if let model {
                let file = folder.appending(path: "models.json")
                guard let entry = Codex.entry(path, model), (try? JSON.object([("models", .list([entry]))]).data.write(to: file)) != nil else {
                    try? files.removeItem(at: folder)
                    return nil
                }
                settings.append("model_catalog_json=\"\(file.path)\"")
            }
            settings = Codex.known(settings, to: path, program)
            // Without its own list, the model would get the tools of Codex.
            guard model == nil || settings.contains(where: { $0.hasPrefix("model_catalog_json=") }) else {
                try? files.removeItem(at: folder)
                return nil
            }
            line = Codex.locked(program, state: place) + ["app-server"] + settings.flatMap { ["-c", $0] }
            environment = Codex.quiet.merging(["TMPDIR": place]) { $1 }
        }

        func clear() { try? FileManager.default.removeItem(at: folder) }
    }
}

/// `codex app-server`, and the questions that go to it.
/// https://learn.chatgpt.com/docs/app-server
@MainActor
final class AppServer {
    /// Codex tells something.
    var onNote: ((String, JSON) -> Void)?
    /// Codex wants something, and waits for the answer to this number.
    var onCall: ((JSON, String, JSON) -> Void)?
    var onClose: (() -> Void)?

    private let program: Session
    private let line: [String]
    private let environment: [String: String]
    private let room: Codex.Room?
    private var answers: [Int: (JSON) -> Void] = [:]
    private var count = 0
    private var over = false

    init(_ room: Codex.Room) {
        (self.room, line, environment) = (room, room.line, room.environment)
        program = ClaudeSession(path: line[0], folder: room.empty)
    }

    /// For a Codex that is only played.
    init(played program: Session) { (self.program, room, line, environment) = (program, nil, [""], [:]) }

    func open() {
        program.onLine = { [weak self] in self?.read($0) }
        program.onClose = { [weak self] _ in
            guard let self, !over else { return }
            onClose?()
            close()
        }
        program.start(arguments: Array(line.dropFirst()), environment: environment)
        // Tools of one's own are still an experiment of the app server, and want this word.
        ask("initialize", ["clientInfo": ["name": "fastdive", "title": "Fastdive", "version": "1"], "capabilities": ["experimentalApi": true]]) { _ in }
        write(["method": "initialized"])
    }

    /// The answer has a `result` or an `error`, and neither when Codex ended.
    func ask(_ method: String, _ parameters: JSON, then: @escaping (JSON) -> Void) {
        guard !over else { return then(.null) }
        count += 1
        answers[count] = then
        write(["id": .init(integerLiteral: count), "method": .text(method), "params": parameters])
    }

    func answer(_ id: JSON, _ result: JSON) { write(["id": id, "result": result]) }
    func refuse(_ id: JSON) { write(["id": id, "error": ["code": -32601, "message": "Fastdive does not do this."]]) }

    func close() {
        guard !over else { return }
        over = true
        program.stop()
        if let room { DispatchQueue.global().asyncAfter(deadline: .now() + 1) { room.clear() } }
        let left = answers.values
        answers = [:]
        left.forEach { $0(.null) }
    }

    private func write(_ line: JSON) { if !over { program.send(line.data) } }

    private func read(_ data: Data) {
        guard !over, let line = JSON(data) else { return }
        let (method, id) = (line["method"].string, line["id"])
        if method.isEmpty {
            if let id = id.int { answers.removeValue(forKey: id)?(line) }
        } else if id.data == JSON.null.data {
            onNote?(method, line["params"])
        } else {
            onCall?(id, method, line["params"])
        }
    }
}

/// One running Codex. The engine hears the lines of Claude Code from it, as from `DirectSession`.
///
/// Codex gives a tool call only when all of it is written, so its first step can not begin earlier.
@MainActor
final class CodexSession: Session {
    var onLine: ((Data) -> Void)?
    var onClose: ((String) -> Void)?

    private let path: String
    private let model: String
    private let refused: () -> Void
    /// How long it may take to start, in seconds.
    var patience = 30.0
    private let played: Session?
    private let network = NWPathMonitor()
    /// Whether this Mac has a network at all.
    var online: () -> Bool

    private var server: AppServer?
    private var system = ""
    /// Counts starts, so that nothing of an old one is taken for the new one.
    private var run = 0
    private var now = State()

    /// All that ends with the program.
    private struct State {
        /// The servers for tools that the person gave Codex. Nil until Codex told.
        var others: [String]?
        var tools: JSON?
        /// The engine's question whether all is up. Its answer waits for the thread: the engine starts
        /// a session that ends again and again only a few times, unless it was up in between.
        var start: JSON?
        var hooks: [(tools: String, id: JSON)] = []
        var thread: String?

        /// A request of the engine runs, or waits for the thread or for the end of an old turn.
        var busy = false
        /// What this request says, until Codex has it.
        var next: [Part]?
        var waiting: [[Part]] = []
        /// The turn that Codex works on, by its own name.
        var turn: String?
        /// Nobody waits for that turn any more, but Codex still has to end it.
        var ending = false
        var asked: [String: Question] = [:]
        var count = 0

        /// An answer of the model is being written, and this is its text.
        var writing = false
        var said = ""
        /// Calls that Codex did not finish yet.
        var open: Set<String> = []
        /// The engine needs no more words from the model.
        var enough = false
        /// How much the last answer had to read.
        var reads = 0
        var tries = 0
        var since = Date()
        /// How much of the person's plan is used.
        var limits = JSON.null
    }

    private enum Question {
        case tools(JSON)
        /// The number of Codex's own question, and the tool.
        case call(JSON, tool: String, id: JSON)
        case hook(JSON, JSON)
    }

    /// `refused` is called when Codex is not signed in any more.
    init(path: String, model: String, refused: @escaping () -> Void, played: Session? = nil) {
        (self.path, self.model, self.refused, self.played) = (path, model, refused, played)
        online = { [network] in network.currentPath.status != .unsatisfied }
        network.start(queue: .main)
    }

    deinit { network.cancel() }

    func start(arguments: [String], environment: [String: String]) {
        stop()
        if let i = arguments.firstIndex(of: "--system-prompt"), i + 1 < arguments.count { system = arguments[i + 1] }
        if let played { return open(AppServer(played: played)) }
        let run = run
        DispatchQueue.global(qos: .userInitiated).async { [path, model] in
            let room = Codex.Room(path, model: model)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.run == run else { room?.clear(); return }
                    guard let room else { return self.end("Codex does not start. Please install it again.") }
                    self.open(AppServer(room))
                }
            }
        }
    }

    func stop() {
        run += 1
        close()
    }

    /// Lets go of the program. That answers all that it was asked, and none of these answers counts now.
    private func close() {
        let last = server
        (server, now) = (nil, State())
        last?.close()
    }

    private func open(_ server: AppServer) {
        self.server = server
        server.onNote = { [weak self] in self?.hear($0, $1) }
        server.onCall = { [weak self] in self?.wanted($0, $1, $2) }
        server.onClose = { [weak self] in self?.end("Codex stopped by itself. Please ask again.") }
        server.open()
        // One that says nothing would be "Connecting…" for ever.
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self, weak server] in
            if let self, let server, self.server === server, now.thread == nil { end("Codex does not start. Please install it again.") }
        }
        server.ask("config/read", ["includeLayers": false]) { [weak self, weak server] answer in
            guard let self, self.server === server, server != nil else { return }
            guard case .object = answer["result"]["config"] else { return end("Codex does not tell its settings.") }
            if case .object(let all) = answer["result"]["config"]["mcp_servers"] { now.others = all.map(\.key) } else { now.others = [] }
            think()
        }
    }

    /// Opens a thread. It is kept nowhere, and has Fastdive's prompt and tools in place of Codex's own.
    private func think() {
        guard let server, let others = now.others, let tools = now.tools, now.thread == nil else { return }
        server.ask("thread/start", [
            "ephemeral": true, "model": .text(model), "modelProvider": "openai", "baseInstructions": .text(system), "developerInstructions": "",
            // No place to work in, nothing to ask for, and no servers of the person's.
            "environments": [], "sandbox": "read-only", "approvalPolicy": "never",
            "config": ["mcp_servers": .object(others.map { ($0, ["enabled": false]) })],
            "dynamicTools": .list(tools.items.map { ["type": "function", "name": $0["name"], "description": $0["description"], "inputSchema": $0["inputSchema"]] }),
        ]) { [weak self, weak server] answer in
            guard let self, self.server === server, server != nil else { return }
            let result = answer["result"]
            guard !result["thread"]["id"].string.isEmpty, result["sandbox"]["type"].string == "readOnly", result["approvalPolicy"].string == "never" else {
                return end("Codex does not start a talk. A newer Codex may help.")
            }
            now.thread = result["thread"]["id"].string
            if let id = now.start { tell(["type": "control_response", "response": ["subtype": "success", "request_id": id]]) }
            now.start = nil
            go()
        }
    }

    // MARK: The engine

    func send(_ line: Data) {
        guard let line = JSON(line) else { return }
        switch line["type"].string {
        case "control_request": control(line["request_id"], line["request"])
        case "control_response": answered(line["response"])
        case "user": begin(line["message"]["content"].items.compactMap(Self.part))
        default: break
        }
    }

    private func control(_ id: JSON, _ request: JSON) {
        if request["subtype"].string == "initialize" {
            now.hooks = request["hooks"]["PostToolUse"].items.flatMap { hook in hook["hookCallbackIds"].items.map { (hook["matcher"].string, $0) } }
            return ask(.tools(id), message("tools/list", [:]))
        }
        tell(["type": "control_response", "response": ["subtype": "success", "request_id": id]])
        if request["subtype"].string == "interrupt", now.busy {
            drop()
            finish("", as: "error_during_execution", failed: true)
        }
    }

    private func answered(_ response: JSON) {
        guard let question = now.asked.removeValue(forKey: response["request_id"].string) else { return }
        let answer = response["response"]
        let result = answer["mcp_response"]["result"]
        switch question {
        case .tools(let id):
            (now.tools, now.start) = (result["tools"], id)
            think()
        case .call(let number, let tool, let id):
            let failed = result["isError"].bool ?? true
            let reply: JSON = ["success": .init(booleanLiteral: !failed), "contentItems": .list(result["content"].items.compactMap(Self.part).map { part in
                switch part {
                case .text(let text): ["type": "inputText", "text": .text(text)]
                case .picture(let type, let data): ["type": "inputImage", "imageUrl": Self.picture(type, data)]
                }
            })]
            if !failed, let hook = now.hooks.first(where: { $0.tools.split(separator: "|").contains { $0 == tool || $0.hasSuffix("__\(tool)") } }) {
                return ask(.hook(number, reply), ["subtype": "hook_callback", "callback_id": hook.id, "tool_use_id": id, "input": ["hook_event_name": "PostToolUse"]])
            }
            server?.answer(number, reply)
        case .hook(let number, let reply):
            // A later call in the same answer can still have something to do.
            now.enough = answer["continue"].bool == false
            server?.answer(number, reply)
        }
    }

    private static func part(_ block: JSON) -> Part? {
        switch (block["type"].string, block["source"]) {
        case ("text", _): .text(block["text"].string)
        case ("image", .object(let source)): .picture(type: JSON.object(source)["media_type"].string, data: JSON.object(source)["data"])
        case ("image", _): .picture(type: block["mimeType"].string, data: block["data"])
        default: nil
        }
    }

    /// The picture itself, inside the line. No file of it is ever made.
    private static func picture(_ type: String, _ data: JSON) -> JSON {
        guard case .atom(let raw) = data else { return .null }
        return .atom(Data("\"data:\(type);base64,".utf8) + raw.dropFirst())
    }

    private func message(_ method: JSON, _ parameters: JSON) -> JSON {
        ["subtype": "mcp_message", "server_name": "mac", "message": ["jsonrpc": "2.0", "id": .init(integerLiteral: now.count + 1), "method": method, "params": parameters]]
    }

    private func ask(_ question: Question, _ request: JSON) {
        now.count += 1
        now.asked["\(now.count)"] = question
        tell(["type": "control_request", "request_id": .text("\(now.count)"), "request": request])
    }

    /// The engine answers some lines at once, so none reaches it from inside another.
    private func tell(_ line: JSON) {
        let (data, run) = (line.data, run)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if self.run == run { self.onLine?(data) } }
        }
    }

    private func tell(event: JSON) { tell(["type": "stream_event", "event": event, "parent_tool_use_id": .null]) }

    // MARK: Turns

    private func begin(_ words: [Part]) {
        if now.busy { return now.waiting.append(words) }
        (now.busy, now.next) = (true, words)
        go()
    }

    /// Gives the request to Codex, when it is free. Words that come during a turn would only join it.
    private func go() {
        guard let server, let thread = now.thread, !now.ending, let words = now.next else { return }
        (now.next, now.tries, now.since, now.enough) = (nil, 0, Date(), false)
        let input = words.map { part -> JSON in
            switch part {
            case .text(let text): ["type": "text", "text": .text(text)]
            case .picture(let type, let data): ["type": "image", "url": Self.picture(type, data)]
            }
        }
        server.ask("turn/start", ["threadId": .text(thread), "input": .list(input), "effort": "low", "summary": "none"]) { [weak self, weak server] answer in
            guard let self, self.server === server, server != nil else { return }
            now.turn = answer["result"]["turn"]["id"].string
            guard now.turn?.isEmpty == false else {
                now.turn = nil
                if now.ending { now.ending = false; return go() }
                return fail(.odd("turn"))
            }
            if now.ending { cut() }
        }
    }

    private func hear(_ note: String, _ p: JSON) {
        switch note {
        case "account/rateLimits/updated": now.limits = p["rateLimits"]
        case "turn/completed": ended(p["turn"])
        default: if now.busy, !now.ending, now.next == nil { follow(note, p) }
        }
    }

    private func follow(_ note: String, _ p: JSON) {
        let item = p["item"]
        switch note {
        case "item/started":
            // None of these can happen. If one does, this Codex is not one to go on with.
            if ["commandExecution", "fileChange", "mcpToolCall", "webSearch", "imageGeneration", "collabAgentToolCall"].contains(item["type"].string) {
                return end("Codex wanted to do something that Fastdive does not allow.")
            }
            if item["type"].string == "dynamicToolCall" { now.open.insert(item["id"].string) }
        case "item/agentMessage/delta":
            write()
            now.said += p["delta"].string
            tell(event: ["type": "content_block_delta", "delta": ["type": "text_delta", "text": p["delta"]]])
        case "item/completed":
            now.open.remove(item["id"].string)
            settle()
        case "thread/tokenUsage/updated":
            // It comes after every answer of the model.
            now.reads = p["tokenUsage"]["last"]["inputTokens"].int ?? now.reads
            written()
        case "error":
            // Without another try, the turn ends right after this.
            if p["willRetry"].bool == true { again(p["error"]) }
        default: break
        }
    }

    /// The model begins an answer.
    private func write() {
        guard !now.writing else { return }
        (now.writing, now.said, now.enough) = (true, "", false)
        tell(event: ["type": "message_start", "message": ["usage": ["input_tokens": .init(integerLiteral: now.reads)]]])
    }

    /// The answer is complete. The engine ends a turn early only when no other call is still to come.
    private func written() {
        guard now.writing else { return }
        now.writing = false
        tell(event: ["type": "message_stop"])
        settle()
    }

    /// Ends the turn when the engine needs nothing more. Codex has the results by then, so it knows
    /// next time what was done.
    private func settle() {
        guard now.enough, !now.writing, now.open.isEmpty, now.asked.isEmpty else { return }
        drop()
        finish("")
    }

    /// Codex wants something: a tool of Fastdive's, or a yes to something that it does not get.
    private func wanted(_ number: JSON, _ method: String, _ p: JSON) {
        guard method == "item/tool/call" else {
            guard let no = Self.no(method) else { server?.refuse(number); return }
            server?.answer(number, no)
            return
        }
        guard now.busy, !now.ending else {
            server?.answer(number, ["success": false, "contentItems": [["type": "inputText", "text": "The user stopped this."]]])
            return
        }
        write()
        let (tool, id) = (p["tool"].string, p["callId"])
        tell(event: ["type": "content_block_start", "content_block": ["type": "tool_use", "id": id, "name": p["tool"]]])
        tell(event: ["type": "content_block_delta", "delta": ["type": "input_json_delta", "partial_json": .text(String(decoding: p["arguments"].data, as: UTF8.self))]])
        // Codex tells of the end only after the tool is done. There is one call in an answer, and
        // nothing after it, so this is the end, and the engine can stop as soon as all is done.
        written()
        ask(.call(number, tool: tool, id: id), message("tools/call", ["name": p["tool"], "arguments": p["arguments"], "_meta": ["claudecode/toolUseId": id]]))
    }

    /// How each of Codex's questions is told no. All others get an error.
    private static func no(_ method: String) -> JSON? {
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval": ["decision": "decline"]
        case "item/permissions/requestApproval": ["permissions": [:]]
        case "mcpServer/elicitation/request": ["action": "decline"]
        case "item/tool/requestUserInput": ["answers": [:]]
        default: nil
        }
    }

    /// Codex ended a turn.
    private func ended(_ turn: JSON) {
        now.turn = nil
        if now.ending {
            now.ending = false
            return go()
        }
        guard now.busy, now.next == nil else { return }
        // Every other request would be too long as well.
        if turn["error"]["codexErrorInfo"].string == "contextWindowExceeded" { return end("This talk got too long for Codex. Please ask again.") }
        guard turn["status"].string == "completed" else { return fail(trouble(turn["error"])) }
        written()
        finish(now.said)
    }

    /// Lets go of what Codex does now. The next request waits until it has really stopped.
    private func drop() {
        // Codex never heard of this one, and the engine may still be asked for its tools.
        if now.next != nil { return now.next = nil }
        (now.asked, now.open, now.writing, now.enough) = ([:], [], false, false)
        now.ending = true
        cut()
        let since = Date()
        now.since = since
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, now.ending, now.since == since { end("Codex did not stop. Please ask again.") }
        }
    }

    private func cut() {
        guard let thread = now.thread, let turn = now.turn else { return }
        server?.ask("turn/interrupt", ["threadId": .text(thread), "turnId": .text(turn)]) { _ in }
    }

    private func finish(_ text: String, as subtype: JSON = "success", failed: Bool = false) {
        now.busy = false
        tell(["type": "result", "subtype": subtype, "is_error": .init(booleanLiteral: failed), "result": .text(text)])
        if !now.waiting.isEmpty { begin(now.waiting.removeFirst()) }
    }

    // MARK: What goes wrong

    /// Codex tries again by itself, for minutes when there is no internet. Nobody waits that long
    /// for a word, and in the middle of an answer the person would hear its beginning twice.
    private func again(_ error: JSON) {
        now.tries += 1
        guard !online() || now.writing || now.tries >= 3 || Date().timeIntervalSince(now.since) > 5 else { return }
        drop()
        fail(online() ? trouble(error) : .offline)
    }

    /// https://learn.chatgpt.com/docs/app-server#errors
    private func trouble(_ error: JSON) -> Trouble {
        let info = error["codexErrorInfo"]
        var (name, status) = (info.string, 0)
        if case .object(let all) = info, let first = all.first { (name, status) = (first.key, first.value["httpStatusCode"].int ?? 0) }
        switch (name, status) {
        case ("unauthorized", _), (_, 401): return .key
        case ("usageLimitExceeded", _): return .day
        case ("apiKeySpendLimitExceeded", _), ("projectSpendLimitExceeded", _), ("organizationSpendLimitExceeded", _), ("sessionBudgetExceeded", _): return .money
        case ("rateLimitExceeded", _), (_, 429): return .limit
        case ("serverOverloaded", _), ("internalServerError", _), ("policyCapacityUnavailable", _), (_, 500...): return .busy
        case ("cyberPolicy", _), ("bioPolicy", _), ("misalignmentPolicyViolation", _): return .blocked
        case ("modelNotFound", _): return .model
        case ("httpConnectionFailed", _), ("responseStreamConnectionFailed", _), ("responseStreamDisconnected", _), ("responseTooManyFailedAttempts", _), ("", _): return online() ? .broken : .offline
        // A plan without this model has no name of its own for that.
        default: return error["message"].string.contains("model is not supported") ? .model : .odd(name)
        }
    }

    private func fail(_ trouble: Trouble) {
        let words = switch trouble {
        case .key: "Codex is not signed in any more. Please sign in again."
        case .money: "Your account has no more to spend on Codex."
        case .model: "Your ChatGPT plan does not have this model. Please choose another one."
        case .day: "You have used all that your ChatGPT plan gives for now." + (Self.back(now.limits).map { " It gives more \($0)." } ?? "")
        default: trouble.words("Codex")
        }
        finish(words, failed: true)
        // The engine hears the words first, and then it can let go of this session.
        if trouble == .key { refused() }
    }

    /// When a plan that is used up gives more: `at 16:36`, or `on Monday at 16:36`.
    static func back(_ limits: JSON, now: Date = Date()) -> String? {
        let ends = [limits["primary"], limits["secondary"]].filter { ($0["usedPercent"].int ?? 0) >= 100 }.compactMap { $0["resetsAt"].int }
        guard let last = ends.max().map({ Date(timeIntervalSince1970: Double($0)) }), last > now else { return nil }
        let time = last.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(last, inSameDayAs: now) { return "at \(time)" }
        let day = last.timeIntervalSince(now) < 6 * 86400 ? last.formatted(.dateTime.weekday(.wide)) : last.formatted(.dateTime.day().month(.wide))
        return "on \(day) at \(time)"
    }

    /// The program is of no use any more. A request that runs hears it first.
    private func end(_ why: String) {
        let busy = now.busy
        close()
        if busy { tell(["type": "result", "subtype": "success", "is_error": true, "result": .text(why)]) }
        let run = run
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if self.run == run { self.onClose?(why) } }
        }
    }
}
