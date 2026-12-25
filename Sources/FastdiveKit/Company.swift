import Foundation

/// A company whose API takes the Chat Completions of OpenAI.
struct Company: Sendable {
    let name: String
    let host: URL
    /// Where requests go, and the free question that shows whether a key is good.
    var path = "v1/chat/completions"
    var about = "v1/models"
    /// Where one makes a key.
    let page: URL?
    /// The usual one first.
    let models: [Model]
    let goes: String
}

extension Brain {
    var company: Company? { nil }
}

/// An address that the person gave, such as a model on this Mac.
public enum Elsewhere {
    public static var host: URL? {
        get { UserDefaults.standard.string(forKey: "other.host").flatMap(URL.init) }
        set { UserDefaults.standard.set(newValue?.absoluteString, forKey: "other.host") }
    }

    public static var goes: String { "Your words and a picture of the screen go to the address that you give." }

    static var provider: Provider? { nil }
}
