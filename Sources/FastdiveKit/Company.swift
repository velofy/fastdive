import Foundation

/// A company whose API takes the Chat Completions of OpenAI, and where it differs from the others.
struct Company: Sendable {
    let name: String
    var host: URL
    /// Where requests go.
    var path = "v1/chat/completions"
    /// The free question that shows whether a key is good.
    var about = "v1/models"
    /// Where the list of models is, when that is another question.
    var list: String?
    /// Where one makes a key.
    let page: URL?
    /// The usual one first.
    let models: [Model]
    /// What comes after its name when it says where the words go, if the name alone hides something.
    var onward = ""
    /// What the company does with the words and pictures that it gets.
    let goes: String

    /// Makes a model think little or not at all, because this has to feel instant. By the name of
    /// the model, and under "" for all others. One that is not here gets nothing: a wrong word in a
    /// request is an error.
    var calm: [String: JSON] = [:]
    /// How the longest answer is given, and how long it can be.
    var most = (name: "max_tokens", tokens: 16000)
    /// Whether a tool can answer with a picture. If not, it goes in a message of the person after it.
    var showsResults = false
    /// The most pictures in one request.
    var pictures = 20
    var thinking = Thinking.request
    /// Whether a name for the talk helps it to find what it has read before.
    var keepsTalk = false
    /// Models whose names begin like this keep what they have read only when asked, as Claude does.
    var askToKeep: String?
    /// All else that a request needs.
    var more: JSON = [:]
    /// The longest silence. A program on this Mac first has to load its model.
    var patience: TimeInterval = 20

    /// How long the thinking of a model has to go back with its answer.
    enum Thinking { case never, request, always }
}

extension Company {
    /// https://api-docs.deepseek.com/api/create-chat-completion
    static let deepseek = Company(
        name: "DeepSeek",
        host: URL(string: "https://api.deepseek.com")!, path: "chat/completions", about: "models",
        page: URL(string: "https://platform.deepseek.com/api_keys"),
        // https://api-docs.deepseek.com/quick_start/pricing
        models: [Model("deepseek-flash", "DeepSeek Flash"), Model("deepseek-v4-pro", "DeepSeek V4 Pro", sees: false)],
        // https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html
        onward: ", in China", goes: "It keeps them there, and may train on them unless you object.",
        // https://api-docs.deepseek.com/guides/thinking_mode
        calm: ["": ["thinking": ["type": "disabled"]]],
        showsResults: true, thinking: .always)

    /// https://docs.together.ai/reference/chat-completions
    static let together = Company(
        name: "Together AI",
        host: URL(string: "https://api.together.ai")!,
        page: URL(string: "https://api.together.ai/settings/projects/~current/api-keys"),
        // https://docs.together.ai/docs/serverless/models
        models: [Model("moonshotai/Kimi-K3", "Kimi K3"), Model("Qwen/Qwen3.5-9B", "Qwen3.5 9B"), Model("zai-org/GLM-5.3-Flash", "GLM-5.3 Flash", sees: false)],
        // https://docs.together.ai/docs/administration/zero-data-retention
        goes: "It does not keep them for new accounts, and trains on them only if you allow it.",
        // https://docs.together.ai/docs/inference/chat/reasoning
        calm: ["moonshotai/Kimi-K3": ["reasoning": ["enabled": false]], "Qwen/Qwen3.5-9B": ["reasoning": ["enabled": false]],
               "zai-org/GLM-5.3-Flash": ["reasoning_effort": "low"]],
        keepsTalk: true)

    /// https://console.groq.com/docs/api-reference#chat-create
    static let groq = Company(
        name: "Groq",
        host: URL(string: "https://api.groq.com")!, path: "openai/v1/chat/completions", about: "openai/v1/models",
        page: URL(string: "https://console.groq.com/keys"),
        // https://console.groq.com/docs/models
        models: [Model("qwen/qwen3.8-27b", "Qwen3.8 27B"), Model("openai/gpt-oss-120b", "GPT-OSS 120B", sees: false), Model("openai/gpt-oss-20b", "GPT-OSS 20B", sees: false)],
        // https://console.groq.com/docs/your-data and https://console.groq.com/docs/rate-limits
        goes: "It does not keep them, except for up to 30 days to look into a fault or misuse. A free key is too small for this work.",
        // https://console.groq.com/docs/reasoning
        calm: ["qwen/qwen3.8-27b": ["reasoning_effort": "none"], "openai/gpt-oss-120b": ["reasoning_effort": "low"], "openai/gpt-oss-20b": ["reasoning_effort": "low"]],
        most: ("max_completion_tokens", 8000),
        // https://console.groq.com/docs/vision
        pictures: 3,
        // https://console.groq.com/docs/model/qwen/qwen3.8-27b
        thinking: .never)

    /// https://docs.mistral.ai/api/endpoint/chat
    static let mistral = Company(
        name: "Mistral",
        host: URL(string: "https://api.mistral.ai")!,
        page: URL(string: "https://console.mistral.ai/api-keys"),
        // https://docs.mistral.ai/inference/model-selection
        models: [Model("mistral-small-2603", "Mistral Small 4"), Model("mistral-large-4-0", "Mistral Large 4")],
        // https://help.mistral.ai/en/articles/347617 and https://legal.mistral.ai/terms/privacy-policy
        goes: "It keeps them for 30 days, and may train on them unless you turn that off in your account.",
        // https://docs.mistral.ai/inference/conversations/reasoning
        calm: ["mistral-small-2603": ["reasoning_effort": "none"], "mistral-large-4-0": ["reasoning_effort": "low"]],
        showsResults: true,
        // A field that it does not know is an error.
        thinking: .never,
        // https://docs.mistral.ai/inference/conversations/advanced/prompt-caching
        keepsTalk: true)

    /// https://docs.grok.com/developers/rest-api-reference/inference/chat-completions
    static let xai = Company(
        name: "xAI",
        // This list tells which models can see, and has only those to talk to.
        // https://docs.x.ai/developers/rest-api-reference/inference/models#list-language-models
        host: URL(string: "https://api.grok.com")!, list: "v1/language-models",
        page: URL(string: "https://console.x.ai/team/default/api-keys"),
        // https://docs.grok.com/developers/models
        models: [Model("grok-4.3", "Grok 4.3"), Model("grok-4.7", "Grok 4.7")],
        // Its pages have the new name of the company, and its keys and addresses the old one.
        // https://docs.grok.com/developers/faq/security
        onward: ", now called SpaceXSI", goes: "It keeps them for 30 days, and does not train on them unless you allow it.",
        // https://docs.grok.com/developers/models/grok-4.3
        calm: ["grok-4.3": ["reasoning_effort": "none"], "grok-4.7": ["reasoning_effort": "low"]],
        most: ("max_completion_tokens", 16000),
        thinking: .never, keepsTalk: true)

    /// It lists its models for everybody, so its free question is one about the key.
    /// https://openrouter.ai/docs/api/api-reference/chat/create-a-chat-completion
    static let openrouter = Company(
        name: "OpenRouter",
        host: URL(string: "https://openrouter.ai")!, path: "api/v1/chat/completions", about: "api/v1/key", list: "api/v1/models",
        page: URL(string: "https://openrouter.ai/keys"),
        // https://openrouter.ai/api/v1/models
        models: [Model("openai/gpt-6.1-terra", "GPT-6.1 Terra"), Model("anthropic/claude-sonnet-5.6", "Claude Sonnet 5.6"),
                 Model("google/gemini-helium", "Gemini Helium"), Model("deepseek/deepseek-v4.1-flash-1214", "DeepSeek V4.1 Flash")],
        // https://openrouter.ai/docs/guides/privacy/data-collection
        onward: ", and from there to a company that runs the model", goes: "Fastdive asks for one that does not collect them.",
        // What a model does not know becomes the nearest that it knows.
        // https://openrouter.ai/docs/guides/best-practices/reasoning-tokens
        calm: ["": ["reasoning": ["effort": "low"]], "deepseek/deepseek-v4.1-flash-1214": ["reasoning": ["effort": "none"]]],
        // https://openrouter.ai/docs/guides/best-practices/prompt-caching
        keepsTalk: true, askToKeep: "anthropic/",
        // https://openrouter.ai/docs/guides/routing/provider-selection
        more: ["provider": ["data_collection": "deny"]])

    /// https://docs.fireworks.ai/api-reference/post-chatcompletions
    static let fireworks = Company(
        name: "Fireworks",
        host: URL(string: "https://api.fireworks.ai")!, path: "inference/v1/chat/completions", about: "inference/v1/models",
        page: URL(string: "https://app.fireworks.ai/settings/users/api-keys"),
        // DeepSeek itself advises this one or a newer one for work on a computer.
        // https://docs.fireworks.ai/guides/recommended-models and https://api-docs.deepseek.com/guides/computer_use
        models: [Model("accounts/fireworks/models/deepseek-v4p1-flash-1214", "DeepSeek V4.1 Flash"), Model("accounts/fireworks/models/kimi-k3", "Kimi K3"),
                 Model("accounts/fireworks/models/glm-5p3-flash", "GLM 5.3 Flash")],
        // https://docs.fireworks.ai/guides/security_compliance/data_handling
        goes: "It does not keep them unless you allow it.",
        // https://docs.fireworks.ai/api-reference/post-chatcompletions
        calm: ["accounts/fireworks/models/deepseek-v4p1-flash-1214": ["reasoning_effort": "none"], "accounts/fireworks/models/kimi-k3": ["reasoning_effort": "none"],
               "accounts/fireworks/models/glm-5p3-flash": ["reasoning_effort": "low"]],
        // https://docs.fireworks.ai/guides/prompt-caching
        keepsTalk: true)

    /// https://inference-docs.cerebras.ai/api-reference/chat-completions
    static let cerebras = Company(
        name: "Cerebras",
        host: URL(string: "https://api.cerebras.ai")!,
        page: URL(string: "https://cloud.cerebras.ai"),
        // https://inference-docs.cerebras.ai/models/overview
        models: [Model("qwen-3.8-27b", "Qwen3.8 27B"), Model("inkling-2-small", "Inkling 2 Small"), Model("gpt-oss-120b", "GPT-OSS 120B", sees: false)],
        // https://www.cerebras.ai/privacy-policy
        goes: "It does not keep them.",
        // https://inference-docs.cerebras.ai/capabilities/reasoning
        calm: ["qwen-3.8-27b": ["reasoning_effort": "none"], "inkling-2-small": ["reasoning_effort": "none"], "gpt-oss-120b": ["reasoning_effort": "low"]],
        // All of it is taken from the limit for a minute until the answer is there, also what is not
        // used in the end.
        // https://inference-docs.cerebras.ai/support/rate-limits
        most: ("max_completion_tokens", 8000),
        // A free key takes no more. https://inference-docs.cerebras.ai/capabilities/image-inputs
        pictures: 2)
}

extension Brain {
    var company: Company? {
        switch self {
        case .code, .codex, .claude, .openai, .gemini: nil
        case .deepseek: .deepseek
        case .together: .together
        case .openrouter: .openrouter
        case .groq: .groq
        case .mistral: .mistral
        case .xai: .xai
        case .fireworks: .fireworks
        case .cerebras: .cerebras
        case .other: Elsewhere.company
        }
    }

    /// Whether the model in use can look at a picture. One that Fastdive does not know can't, unless
    /// `choose` said so: a model without eyes refuses a picture, and one with eyes can do without.
    public var sees: Bool {
        models.first { $0.id == pick }?.sees ?? (self == .other ? Elsewhere.sees : UserDefaults.standard.bool(forKey: "sees.\(rawValue)"))
    }

    /// Uses this model from now on, and remembers whether it can see.
    public func choose(_ model: Model) {
        pick = model.id
        if self == .other { Elsewhere.sees = model.sees } else { UserDefaults.standard.set(model.sees ? true : nil, forKey: "sees.\(rawValue)") }
    }
}
