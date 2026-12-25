import Foundation

/// What Fastdive thinks with. The person chooses.
public enum Brain: String, CaseIterable, Sendable {
    /// Programs on this Mac, with the person's own plan.
    case code, codex
    /// Companies with an API of their own.
    case claude, openai, gemini
    /// Companies that take the Chat Completions of OpenAI. What they need is in `Company`.
    case deepseek, together, openrouter, groq, mistral, xai, fireworks, cerebras
    /// Any other address that takes them too, also one on this Mac. See `Elsewhere`.
    case other

    public var name: String {
        switch self {
        case .code: "Claude Code"
        case .codex: "Codex"
        case .claude: "Claude API"
        case .openai: "OpenAI"
        case .gemini: "Google Gemini"
        case .other: "Another address"
        default: company?.name ?? rawValue
        }
    }

    /// It is a program on this Mac that the person signs in to, and takes no key.
    public var isProgram: Bool { self == .code || self == .codex }

    /// Where the words and the picture of the screen go.
    public var goes: String {
        switch self {
        case .code: "Your words and a picture of the screen go to Anthropic, through your own Claude account."
        case .codex: "New, and not tried much yet. Your words and a picture of the screen go to OpenAI, through your own ChatGPT account."
        case .claude: "Your words and a picture of the screen go to Anthropic, with your own key. You pay Anthropic for what you use."
        case .gemini: "New, and not tried much yet. Your words and a picture of the screen go to Google, with your own key. With a free key, Google may use them, and people there may see them."
        case .openai: "New, and not tried much yet. Your words and a picture of the screen go to OpenAI, with your own key. You pay OpenAI for what you use."
        case .other: Elsewhere.goes
        default: company?.goes ?? ""
        }
    }

    /// Where one makes a key.
    public var page: URL? {
        switch self {
        case .code, .codex, .other: nil
        case .claude: URL(string: "https://platform.claude.com/keys/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .openai: URL(string: "https://platform.openai.com/settings/organization/api-keys")
        default: company?.page
        }
    }

    /// Whose key this is, when its first letters tell. Others than OpenAI also begin theirs with
    /// sk-, so an old one of OpenAI is known by the letters that all of its keys have inside.
    public static func whose(_ key: String) -> Brain? {
        func begins(_ all: String...) -> Bool { all.contains(where: key.hasPrefix) }
        if begins("sk-ant-") { return .claude }
        if begins("AIza", "AQ.") { return .gemini }
        return begins("sk-proj-", "sk-svcacct-", "sk-admin-") || begins("sk-") && key.contains("T3BlbkFJ") ? .openai : nil
    }

    private var provider: Provider? {
        switch self {
        case .code, .codex: nil
        case .claude: Anthropic()
        case .gemini: Google()
        case .openai: OpenAI()
        case .other: Elsewhere.provider
        default: company.map { Chat($0, model: pick) }
        }
    }

    /// Whether the person still has to give a key, or an address.
    public var lacksKey: Bool {
        switch self {
        case .code, .codex: false
        case .other: Elsewhere.host == nil
        default: !Keychain.own.has(rawValue)
        }
    }

    /// Whether it can be used, and what it takes: the path of the program, or the key.
    public func check() -> (state: ClaudeCode.State, means: String?) {
        switch self {
        case .code: return ClaudeCode.check()
        case .codex: return Codex.check()
        default: break
        }
        let key = Keychain.own.read(rawValue)
        // An address of the person's own may want no key.
        if self == .other { return (Elsewhere.host == nil ? .missing : .ready, key ?? "") }
        return (key == nil ? .missing : .ready, key)
    }

    /// `refused` is called when a key, or a sign-in, turns out to be no good.
    @MainActor
    public func session(with means: String, refused: @escaping () -> Void) -> Session {
        switch self {
        case .code: ClaudeSession(path: means, model: pick)
        case .codex: CodexSession(path: means, model: pick) {
                Codex.lose()
                refused()
            }
        default: provider.map { DirectSession($0, key: means, refused: refused) } ?? ClaudeSession(path: means)
        }
    }

    // MARK: Programs

    /// Installs the program, for Terminal.
    public var install: String { self == .codex ? Codex.install : ClaudeCode.install }

    /// Signs in to it, for Terminal.
    public func signIn(_ path: String?) -> String {
        self == .codex ? "'\(path ?? "codex")' login" : "'\(path ?? "claude")' auth login"
    }

    /// Asks the provider whether the key is good, for free. The answer is nil, or what is wrong.
    @MainActor
    public func test(_ key: String) async -> String? {
        guard let provider else { return nil }
        // Every key is plain letters. Anything else was copied by mistake, and stays here.
        guard !key.isEmpty, key.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return Trouble.key.words(provider.name) }
        let channel = Channel()
        defer { channel.close() }
        let answer = await withCheckedContinuation { done in
            channel.send(provider.request(provider.about, key: key)) { done.resume(returning: $0) }
        }
        return provider.trouble(answer)?.words(provider.name)
    }
}
