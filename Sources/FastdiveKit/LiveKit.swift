import CryptoKit
import Foundation

/// The person's own LiveKit project, which carries the sound of a call. When Fastdive calls them,
/// this opens the room for it and brings the helper in.
@MainActor
public final class LiveKit {
    public let address: String
    private let host: URL
    private let key: String
    private let secret: String
    private let agent: String
    private let channel = Channel()

    /// `settings` is the helper's own file with a name and a value on each line.
    public init?(settings: String) {
        var all: [String: String] = [:]
        for line in settings.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { all[parts[0]] = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        }
        guard let address = all["LIVEKIT_URL"], var url = URLComponents(string: address), let name = url.host, url.user == nil,
              let key = all["LIVEKIT_API_KEY"], let secret = all["LIVEKIT_API_SECRET"], let agent = all["AGENT_NAME"], ![key, secret, agent].contains("") else { return nil }
        // Only a test on this Mac goes without encryption.
        guard url.scheme == "wss" || url.scheme == "ws" && name == "127.0.0.1" else { return nil }
        url.scheme = url.scheme == "wss" ? "https" : "http"
        url.path = "/twirp/"
        guard let host = url.url else { return nil }
        (self.address, self.host, self.key, self.secret, self.agent) = (address, host, key, secret, agent)
    }

    /// Opens a room and sends the helper there. The answer is its name in the room, as soon as it
    /// could speak, or nil when it does not come.
    public func open(_ room: String, patience: Double = 12) async -> String? {
        guard await ask("livekit.AgentDispatchService/CreateDispatch", ["room": .text(room), "agent_name": .text(agent)], room) != nil else { return nil }
        let last = Date() + patience
        while Date() < last, !Task.isCancelled {
            let there = await ask("livekit.RoomService/ListParticipants", ["room": .text(room)], room)
            if let helper = there?["participants"].items.first(where: { !$0["tracks"].items.isEmpty }) { return helper["identity"].string }
            try? await Task.sleep(for: .seconds(min(0.5, patience / 10)))
        }
        return nil
    }

    /// Sends everybody out of the room. After that, this is of no more use.
    public func close(_ room: String) async {
        _ = await ask("livekit.RoomService/DeleteRoom", ["room": .text(room)], room)
        channel.close()
    }

    /// What lets Chert into this one room, to speak and to hear, for as long as a call can last.
    public func pass(to room: String) -> String {
        token(["roomJoin": true, "canPublish": true, "canSubscribe": true, "room": .text(room)], for: "chert-" + room, minutes: 60)
    }

    private func ask(_ what: String, _ body: JSON, _ room: String) async -> JSON? {
        var request = URLRequest(url: host.appending(path: what))
        request.httpMethod = "POST"
        request.httpBody = body.data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + token(["roomAdmin": true, "roomCreate": true, "room": .text(room)], for: "fastdive", minutes: 2), forHTTPHeaderField: "Authorization")
        let answer = await withCheckedContinuation { done in _ = channel.send(request) { done.resume(returning: $0) } }
        return answer.error == nil && answer.status == 200 ? JSON(answer.body) : nil
    }

    private func token(_ may: JSON, for name: String, minutes: Int) -> String {
        let now = Int(Date().timeIntervalSince1970)
        // The clocks of two computers are never quite the same.
        let claims: JSON = ["iss": .text(key), "sub": .text(name), "nbf": .init(integerLiteral: now - 10), "exp": .init(integerLiteral: now + minutes * 60), "video": may]
        let text = Self.web(Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8)) + "." + Self.web(claims.data)
        let seal = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return text + "." + Self.web(Data(seal))
    }

    private static func web(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
