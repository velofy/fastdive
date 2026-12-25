import Foundation

/// The Chat Completions of OpenAI, which most other companies take too.
struct Chat: Provider {
    let company: Company
    let model: String

    init(_ company: Company, model: String) { (self.company, self.model) = (company, model) }

    var name: String { company.name }
    var host: URL { company.host }
    var path: String { company.path }
    var about: String { company.about }

    func sign(_ request: inout URLRequest, with key: String) {
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    }

    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON { .null }
    func reader() -> Reader { ChatReader() }
    func lasts(_ part: JSON) -> Bool { true }
    func trouble(status: Int, body: JSON) -> Trouble? { nil }
}

private final class ChatReader: Reader {
    private(set) var round = Round()
    func read(_ event: JSON) -> [Heard] { [] }
}
