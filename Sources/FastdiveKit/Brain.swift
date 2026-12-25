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
        case .other: Elsewhere.host.map(Elsewhere.name) ?? "Another address"
        default: company?.name ?? rawValue
        }
    }

    /// It is a program on this Mac that the person signs in to, and takes no key.
    public var isProgram: Bool { self == .code || self == .codex }

    /// Where the words and the picture of the screen go. One sentence has " go to " in it, and
    /// Fastdive speaks that one when somebody chooses another brain by voice.
    public var goes: String {
        switch self {
        case .code: "Your words and a picture of the screen go to Anthropic, through your own Claude account."
        case .codex: "New, and not tried much yet. Your words and a picture of the screen go to OpenAI, through your own ChatGPT account."
        case .claude: "Not tried with a real key yet. Your words and a picture of the screen go to Anthropic, with your own key. You pay Anthropic for what you use."
        case .gemini: "Not tried with a real key yet. Your words and a picture of the screen go to Google, with your own key. With a free key, Google may use them, and people there may see them."
        case .openai: "Not tried with a real key yet. Your words and a picture of the screen go to OpenAI, with your own key. You pay OpenAI for what you use."
        case .other: Elsewhere.goes
        default: company.map { "New, and not tried with a real key yet. Your words\(sees ? " and a picture of the screen" : "") go to \($0.name)\($0.onward), with your own key. You pay \($0.name) for what you use. \($0.goes)" } ?? ""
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

    /// Whose key this is, when its first letters tell. The companies name these in their documentation.
    /// Others than OpenAI also begin theirs with sk-, such as DeepSeek, so an old one of OpenAI is
    /// known by the letters that all of its keys have inside.
    public static func whose(_ key: String) -> Brain? {
        func begins(_ all: String...) -> Bool { all.contains(where: key.hasPrefix) }
        if begins("sk-ant-") { return .claude }
        if begins("AIza", "AQ.") { return .gemini }
        if begins("sk-or-") { return .openrouter }
        if begins("gsk_") { return .groq }
        if begins("xai-") { return .xai }
        if begins("csk-") { return .cerebras }
        if begins("fw_") { return .fireworks }
        if begins("tgp_v1_") { return .together }
        return begins("sk-proj-", "sk-svcacct-", "sk-admin-") || begins("sk-") && key.contains("T3BlbkFJ") ? .openai : nil
    }

    var provider: Provider? { provider(pick) }

    private func provider(_ model: String) -> Provider? {
        switch self {
        case .code, .codex: nil
        case .claude: Anthropic(model: model)
        case .gemini: Google(model: model)
        case .openai: OpenAI(model: model)
        default: company.map { Chat($0, model: model, sees: sees) }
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
        // An address of the person's own may want no key.
        if self == .other { return Elsewhere.means().map { (.ready, $0) } ?? (.missing, nil) }
        let key = Keychain.own.read(rawValue)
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
        // Without its address there is nothing to start. That error names what it could not find, so the
        // key is not in there.
        default: provider.map { DirectSession($0, key: self == .other ? Elsewhere.key(in: means, for: $0.host) : means, refused: refused) } ?? ClaudeSession(path: "/\(name)")
        }
    }

    // MARK: Programs

    /// Installs the program, for Terminal.
    public var install: String { self == .codex ? Codex.install : ClaudeCode.install }

    /// Signs in to it, for Terminal.
    public func signIn(_ path: String?) -> String {
        self == .codex ? "'\(path ?? "codex")' login" : "'\(path ?? "claude")' auth login"
    }

    /// Every key is plain letters. Anything else was copied by mistake, and stays here.
    static func isPlain(_ key: String) -> Bool { key.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F } }

    /// Asks the provider whether the key is good, for free. The answer is nil, or what is wrong.
    @MainActor
    public func test(_ key: String) async -> String? {
        // An address of the person's own is asked in its own way, and may want no key.
        if self == .other, let host = Elsewhere.host { return await Elsewhere.ask(host, key: key).wrong }
        guard let provider else { return nil }
        guard !key.isEmpty, Self.isPlain(key) else { return Trouble.key.words(provider.name) }
        // A key goes only to its own company.
        let owner = Self.whose(key)
        if let name = owner?.name ?? Tongue.whose(key)?.name, owner != self { return "This is a key for \(name), so it only goes there." }
        let usual = models.first.flatMap { $0.id == pick ? nil : self.provider($0.id) }
        return await provider.trouble(with: key, or: usual)?.words(provider.name)
    }
}
