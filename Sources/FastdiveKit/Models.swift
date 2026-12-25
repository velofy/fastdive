import Foundation

/// A model that somebody can choose.
public struct Model: Identifiable, Equatable, Sendable {
    /// What the company calls it in a request.
    public let id: String
    /// What a person calls it.
    public let name: String
    /// Whether it can look at a picture of the screen.
    public let sees: Bool

    public init(_ id: String, _ name: String, sees: Bool = true) { (self.id, self.name, self.sees) = (id, name, sees) }
}

public extension Brain {
    /// The models that Fastdive knows, with the usual one first.
    var models: [Model] {
        switch self {
        case .code, .claude: [Model("claude-sonnet-5-6", "Sonnet 5.6")]
        case .codex: Codex.models
        case .openai: [Model("gpt-6.1-terra", "GPT-6.1 Terra")]
        case .gemini: [Model("gemini-helium", "Gemini Helium")]
        case .other: []
        default: company?.models ?? []
        }
    }

    /// The model in use, as the company calls it. The usual one, unless the person picked another.
    var pick: String {
        get { UserDefaults.standard.string(forKey: "model.\(rawValue)") ?? models.first?.id ?? "" }
        nonmutating set { UserDefaults.standard.set(newValue == models.first?.id || newValue.isEmpty ? nil : newValue, forKey: "model.\(rawValue)") }
    }

    /// The name of the model in use.
    var model: String { models.first { $0.id == pick }?.name ?? pick }

    /// All models that the company offers for this key, asked for free. Empty when it does not tell.
    @MainActor
    func offers() async -> [Model] { [] }
}
