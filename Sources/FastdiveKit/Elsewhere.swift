import Foundation

/// An address that the person gave, such as that of a model on this Mac.
public enum Elsewhere {
    /// The address in use, or nil. A key is for one address, so a new address drops the old key: set
    /// the address first, and save its key after that. `keep` does both.
    public static var host: URL? {
        get { host(in: .standard) }
        set { move(to: newValue, in: .standard, keys: .own) }
    }

    /// Whether its model can look at a picture.
    public static var sees: Bool {
        get { UserDefaults.standard.bool(forKey: "other.sees") }
        set { UserDefaults.standard.set(newValue ? true : nil, forKey: "other.sees") }
    }

    /// Uses this address and model from now on. Without a new key it keeps the old one only if the
    /// address is still the same. The answer is false when the key is not kept: the keychain did not
    /// take it, or it belongs to a company that Fastdive knows.
    @discardableResult
    public static func keep(_ address: URL, model: Model, key: String = "") -> Bool {
        host = address
        Brain.other.choose(model)
        return key.isEmpty || Brain.whose(key) == nil && hold(key)
    }

    /// Keeps the key together with its address. Any program can write the setting that has the address,
    /// and with another one there, the key must not follow.
    @discardableResult
    static func hold(_ key: String, in defaults: UserDefaults = .standard, keys: Keychain = .own) -> Bool {
        host(in: defaults).map { keys.save("\($0.absoluteString) \(key)", as: Brain.other.rawValue) } ?? false
    }

    /// The key that is kept for this address, if it is the one in use. macOS may ask the person first,
    /// so this is not for the main thread.
    public static func key(for address: URL) -> String { means().map { key(in: $0, for: address) } ?? "" }

    /// Forgets the address, its key and its model.
    public static func forget() {
        host = nil
        Brain.other.choose(Model("", "", sees: false))
    }

    static func host(in defaults: UserDefaults) -> URL? { defaults.string(forKey: "other.host").flatMap { read($0).address } }

    static func move(to new: URL?, in defaults: UserDefaults, keys: Keychain) {
        let new = new.flatMap { read($0.absoluteString).address }
        if new.map(origin) != host(in: defaults).map(origin) { keys.remove(Brain.other.rawValue) }
        defaults.set(new?.absoluteString, forKey: "other.host")
    }

    /// What a key belongs to.
    private static func origin(_ address: URL) -> String { "\(address.scheme ?? "")://\(address.host() ?? ""):\(address.port ?? 0)" }

    /// The address and its key as one word, or nil without an address. The app holds on to a key for a
    /// while, and this way it can't meet an address that came later.
    static func means(in defaults: UserDefaults = .standard, keys: Keychain = .own) -> String? {
        while let host = host(in: defaults) {
            let key = key(in: keys.read(Brain.other.rawValue) ?? "", for: host)
            // It can change while macOS asks the person about the key.
            if host == self.host(in: defaults) { return "\(host.absoluteString) \(key)" }
        }
        return nil
    }

    /// The key in there, if it is for the address in use.
    static func key(in means: String, for host: URL?) -> String {
        let parts = means.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let host, URL(string: parts[0]).map(origin) == origin(host) else { return "" }
        return parts[1]
    }

    // MARK: What the person writes

    /// Makes an address of what the person writes, or says what is wrong with it. It can be without
    /// https:// and without a path, and then it gets the usual path, which is /v1.
    public static func read(_ written: String) -> (address: URL?, wrong: String?) {
        let written = written.trimmingCharacters(in: .whitespacesAndNewlines)
        func parts(_ scheme: String) -> URLComponents? { URLComponents(string: scheme + written) }
        var new = parts(written.contains("://") ? "" : "https://")
        guard let host = new?.host?.lowercased(), !host.isEmpty, !host.contains(where: { $0 == "%" || $0.isWhitespace }) else {
            return (nil, "This is not an address. It looks like http://localhost:11434.")
        }
        let place = place(host)
        if !written.contains("://"), place != .far { new = parts("http://") }
        guard var new, let scheme = new.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            return (nil, "An address begins with https://, or with http:// in your own network.")
        }
        guard new.user == nil, new.password == nil else { return (nil, "Leave the name and password out of the address. A key has its own field.") }
        guard new.query == nil, new.fragment == nil else { return (nil, "Leave out what comes after the ? or the # in the address.") }
        guard scheme == "https" || place != .far else {
            return (nil, "Outside your own network, others could read along without https. Use https:// for this address.")
        }
        (new.scheme, new.host) = (scheme, host)
        if new.port == (scheme == "https" ? 443 : 80) { new.port = nil }
        while new.path.hasSuffix("/") { new.path.removeLast() }
        // Some copy the whole address of the request.
        if new.path.hasSuffix("/chat/completions") { new.path.removeLast("/chat/completions".count) }
        if new.path.isEmpty { new.path = "/v1" }
        return (new.url, nil)
    }

    /// How far away a host is. Only the names and numbers that can't be anything else are near.
    enum Place { case mac, near, far }

    static func place(_ host: String) -> Place {
        let host = host.trimmingCharacters(in: ["[", "]"])
        if host == "localhost" { return .mac }
        if host.hasSuffix(".local") { return .near }
        var (four, six) = (in_addr(), in6_addr())
        if inet_pton(AF_INET, host, &four) == 1 {
            let b = withUnsafeBytes(of: four) { Array($0) }
            if b[0] == 127 { return .mac }
            return b[0] == 10 || b[0] == 172 && (16...31).contains(b[1]) || b[0] == 192 && b[1] == 168 || b[0] == 169 && b[1] == 254 ? .near : .far
        }
        if inet_pton(AF_INET6, host, &six) == 1 {
            let b = withUnsafeBytes(of: six) { Array($0) }
            if b.dropLast().allSatisfy({ $0 == 0 }), b[15] == 1 { return .mac }
            return b[0] & 0xFE == 0xFC || b[0] == 0xFE && b[1] & 0xC0 == 0x80 ? .near : .far
        }
        return .far
    }

    private static func place(_ address: URL) -> Place { place(address.host() ?? "") }

    /// On this Mac or in the person's own network.
    static func isNear(_ address: URL) -> Bool { place(address) != .far }

    // MARK: What the person reads

    /// Where the words go now.
    public static var goes: String { goes(to: host, model: Brain.other.pick, sees: host == nil || sees) }

    /// Where the words would go, for a model at this address. The sentence with " go to " says all
    /// that counts, because only that one is spoken.
    public static func goes(to address: URL?, model: String, sees: Bool) -> String {
        let what = "Your words" + (sees ? " and a picture of the screen" : "")
        guard let address else { return "\(what) go to the address that you give. With a model on this Mac, nothing leaves it." }
        // https://docs.ollama.com/cloud
        if isOllama(address), isNear(address), isAway(model) { return "\(what) go to the servers of Ollama on the internet, because this model runs there." }
        let name = name(address)
        switch place(address) {
        case .mac where isOllama(address): return "\(what) go to Ollama on this Mac, and nothing leaves it."
        case .mac: return "\(what) go to \(name) on this Mac, and nothing leaves it unless that program passes it on."
        case .near where address.scheme == "http": return "\(what) go to \(name) in your own network, and others there could read along without https."
        case .near: return "\(what) go to \(name) in your own network."
        case .far: return "\(what) go to \(name), the address that you gave."
        }
    }

    /// What else somebody has to know about a program at this address, or nil.
    /// https://docs.ollama.com/context-length
    public static func advice(for address: URL) -> String? {
        isOllama(address) ? "Ollama reads too little at a time on most Macs. Set the context length in its settings to 32k or more." : nil
    }

    private static func isOllama(_ address: URL) -> Bool { address.port == 11434 }
    /// https://docs.ollama.com/api/tags
    private static func isAway(_ model: String) -> Bool { model.hasSuffix(":cloud") || model.hasSuffix("-cloud") }

    /// What a person calls it: the program on this Mac, or the host.
    public static func name(_ address: URL) -> String {
        if place(address) == .mac, let known = known.first(where: { $0.port == address.port }) { return known.name }
        return (address.host() ?? "") + (address.port.map { ":\($0)" } ?? "")
    }

    // MARK: To think with it

    static var company: Company? {
        guard let host else { return nil }
        return Company(
            name: name(host), host: host, path: "chat/completions", about: "models", page: nil, models: [], goes: goes,
            // The others would not know it, or call it by another name.
            // https://docs.ollama.com/api/openai-compatibility
            calm: isOllama(host) ? ["": ["reasoning_effort": "none"]] : [:],
            most: ("max_tokens", 8000), patience: isNear(host) ? 180 : 60)
    }

    // MARK: To find it

    /// A program with models that runs on this Mac now.
    public struct Program: Identifiable, Equatable, Sendable {
        public let name: String
        public let address: URL
        /// Those that can use tools, as far as it tells.
        public let models: [Model]
        public var id: URL { address }
    }

    private static let known = [(name: "Ollama", port: 11434), (name: "LM Studio", port: 1234)]

    /// Finds Ollama and LM Studio when they run, with their models.
    @MainActor
    public static func near() async -> [Program] {
        await near(known.map { ($0.name, URL(string: "http://127.0.0.1:\($0.port)/v1")!) })
    }

    @MainActor
    static func near(_ all: [(name: String, address: URL)]) async -> [Program] {
        var found: [Program] = []
        for one in all {
            let channel = Channel(to: one.address)
            defer { channel.close() }
            let models = one.name == "Ollama" ? await ollama(one.address, "", channel) : await studio(one.address, "", channel)
            if let models { found.append(Program(name: one.name, address: one.address, models: models)) }
        }
        return found
    }

    /// Asks an address for its models, with this key, for free. Nothing of it is kept. `wrong` says why
    /// it can't be used. Without an error and without models, it works but does not tell its models.
    @MainActor
    public static func ask(_ address: URL, key: String = "") async -> (models: [Model], wrong: String?) {
        let read = read(address.absoluteString)
        guard let address = read.address else { return ([], read.wrong) }
        let name = name(address)
        if let owner = Brain.whose(key) { return ([], "This is a key for \(owner.name), so it only goes there.") }
        guard Brain.isPlain(key) else { return ([], Trouble.key.words(name)) }
        let channel = Channel(to: address)
        defer { channel.close() }
        // These two tell more about their models in their own words.
        if place(address) != .far {
            if isOllama(address), let models = await ollama(address, key, channel) { return (models, nil) }
            if address.port == 1234, let models = await studio(address, key, channel) { return (models, nil) }
        }
        let answer = await send(address.appending(path: "models"), key, channel, wait: 20)
        if answer.status == 200, let list = JSON(answer.body) {
            let all = list["data"].items.isEmpty ? list.items : list["data"].items
            return (all.map { Model($0["id"].string, $0["id"].string, sees: false) }.filter { !$0.id.isEmpty }, nil)
        }
        if answer.error?.code == .cannotConnectToHost { return ([], "Nothing answers at \(name). Does it run?") }
        // Not every program has a list. A request without anything in it costs nothing, and an answer
        // about what it lacks shows that the address is right.
        if answer.status == 200 || answer.status == 404 || answer.status == 405 {
            let empty = await send(address.appending(path: "chat/completions"), key, channel, wait: 20, body: [:])
            if empty.status == 400 || empty.status == 422 { return ([], nil) }
            return ([], "Something answers at \(name), but not as Fastdive needs it. Look at the end of the address: many need /v1 there.")
        }
        let company = Company(name: name, host: address, page: nil, models: [], goes: "")
        return ([], Chat(company, model: "").trouble(answer)?.words(name))
    }

    /// The models of Ollama, or nil when it does not answer.
    /// https://docs.ollama.com/api/tags and https://docs.ollama.com/api-reference/show-model-details
    @MainActor
    private static func ollama(_ address: URL, _ key: String, _ channel: Channel) async -> [Model]? {
        let list = await send(whole(address, "/api/tags"), key, channel)
        guard list.status == 200, let list = JSON(list.body) else { return nil }
        var models: [Model] = []
        for one in list["models"].items.prefix(100) {
            let name = one["name"].string
            // One can run on the servers of Ollama under any name. Only a name that says so is taken, as
            // `goes` would promise that nothing leaves this Mac.
            guard one["remote_host"].string.isEmpty || isAway(name) else { continue }
            let more = JSON(await send(whole(address, "/api/show"), key, channel, body: ["model": .text(name)]).body) ?? .null
            let can = more["capabilities"].items.map(\.string)
            if can.contains("tools") { models.append(Model(name, name, sees: can.contains("vision"))) }
        }
        return models
    }

    /// The models of LM Studio, or nil when it does not answer.
    /// https://lmstudio.ai/docs/developer/rest/list
    @MainActor
    private static func studio(_ address: URL, _ key: String, _ channel: Channel) async -> [Model]? {
        let list = await send(whole(address, "/api/v1/models"), key, channel)
        guard list.status == 200, let list = JSON(list.body), case .list(let all) = list["models"] else { return nil }
        return all.filter { $0["type"].string == "llm" && $0["capabilities"]["trained_for_tool_use"].bool == true }.map {
            Model($0["key"].string, $0["display_name"].string, sees: $0["capabilities"]["vision"].bool == true)
        }
    }

    /// Another path at the same place.
    private static func whole(_ address: URL, _ path: String) -> URL {
        var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        parts?.path = path
        return parts?.url ?? address
    }

    @MainActor
    private static func send(_ url: URL, _ key: String, _ channel: Channel, wait: TimeInterval = 3, body: JSON? = nil) async -> Channel.Answer {
        var request = URLRequest(url: url, timeoutInterval: wait)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.data
        }
        return await withCheckedContinuation { done in channel.send(request) { done.resume(returning: $0) } }
    }
}
