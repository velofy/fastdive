import Foundation

/// The Codex CLI on this Mac: where it is, whether it is signed in, and one session.
public enum Codex {
    public static let install = "npm install -g @openai/codex"

    static let models: [Model] = []

    /// All models that this Codex offers to the person's plan. Empty when it does not tell.
    static func offers(_ path: String) async -> [Model] { [] }

    public static func check() -> (state: ClaudeCode.State, means: String?) { (.missing, nil) }
}

/// One running `codex app-server`.
@MainActor
final class CodexSession: Session {
    var onLine: ((Data) -> Void)?
    var onClose: ((String) -> Void)?

    init(path: String, model: String) {}

    func start(arguments: [String], environment: [String: String]) {}
    func send(_ line: Data) {}
    func stop() {}
}
