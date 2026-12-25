import Foundation
@testable import FastdiveKit
import Testing

/// An address that the person gives. Nothing here touches the real address, its key or its model.
@MainActor
@Suite(.serialized)
final class ElsewhereTests {
    private let suite = "fastdive-elsewhere-test"
    private let store: UserDefaults
    private let keys = Keychain(service: "co.velofy.fastdive.test.\(UUID().uuidString)")

    init() {
        store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
    }

    deinit {
        keys.remove("other")
        store.removePersistentDomain(forName: suite)
    }

    private func url(_ text: String) -> URL { URL(string: text)! }

    @Test func anAddressIsReadAsPeopleWriteIt() {
        for (written, address) in [
            ("localhost:11434", "http://localhost:11434/v1"), (" http://127.0.0.1:1234/ ", "http://127.0.0.1:1234/v1"),
            ("http://localhost:8080/v1/", "http://localhost:8080/v1"), ("http://[::1]:8080", "http://[::1]:8080/v1"),
            ("studio.local:1234", "http://studio.local:1234/v1"), ("192.168.1.20:8000/api", "http://192.168.1.20:8000/api"),
            ("10.0.0.4", "http://10.0.0.4/v1"), ("http://172.31.0.1", "http://172.31.0.1/v1"),
            ("Example.com", "https://example.com/v1"), ("https://example.com:443/openai/v1/chat/completions", "https://example.com/openai/v1"),
            ("HTTPS://example.com/v4", "https://example.com/v4"), ("https://192.168.1.20", "https://192.168.1.20/v1"),
        ] {
            let read = Elsewhere.read(written)
            #expect(read.address?.absoluteString == address && read.wrong == nil, "\(written)")
            // What was read once stays as it is.
            #expect(read.address.flatMap { Elsewhere.read($0.absoluteString).address } == read.address)
        }
    }

    /// Only names and numbers that can't be anywhere else may go without https.
    @Test func plainHTTPStaysNear() {
        for far in ["http://example.com", "http://8.8.8.8", "http://172.32.0.1", "http://172.15.0.1", "http://192.169.0.1", "http://11.0.0.1", "http://localhost.example.com",
                    "http://127.0.0.1.example.com", "http://10.example.com", "http://local", "http://example.local.com", "http://[2001:db8::1]", "http://127.1", "http://2130706433", "http://0x7f.0.0.1"] {
            let read = Elsewhere.read(far)
            #expect(read.address == nil && read.wrong?.contains("https://") == true, "\(far)")
        }
        for (wrong, word) in [("https://me:secret@example.com", "password"), ("http://localhost@example.com", "password"), ("me@localhost:1", "password"),
                              ("https://example.com/v1?key=secret", "?"), ("https://example.com/#x", "#"), ("ftp://example.com", "begins with"), ("file:///etc/hosts", "not an address"),
                              ("", "not an address"), ("two words", "not an address"), ("https://", "not an address")] {
            let read = Elsewhere.read(wrong)
            #expect(read.address == nil && read.wrong?.contains(word) == true && read.wrong?.contains("secret") == false, "\(wrong): \(read.wrong ?? "")")
        }
    }

    @Test func aNewAddressDropsTheOldKey() {
        func move(_ to: String?) { Elsewhere.move(to: to.map(url), in: store, keys: keys) }
        move("http://localhost:11434")
        #expect(Elsewhere.host(in: store)?.absoluteString == "http://localhost:11434/v1")
        keys.save("first", as: "other")
        // Another path at the same place is still the same address.
        move("http://localhost:11434/other/v1")
        #expect(keys.read("other") == "first")
        for new in ["http://localhost:11435", "https://localhost:11435", "https://example.com", "https://example.com:8443", "https://example.org", nil] {
            keys.save("old", as: "other")
            move(new)
            #expect(!keys.has("other") && (Elsewhere.host(in: store) == nil) == (new == nil), "\(new ?? "none")")
        }
        // One that is not allowed is not kept, and nor is the key.
        move("https://example.com")
        keys.save("old", as: "other")
        move("http://example.com")
        #expect(!keys.has("other") && Elsewhere.host(in: store) == nil)
    }

    /// The app holds on to a key for a while. By then the address can be another one.
    @Test func aKeyThatWasReadGoesToItsOwnAddressOnly() {
        #expect(Elsewhere.means(in: store, keys: keys) == nil)
        Elsewhere.move(to: url("https://example.com"), in: store, keys: keys)
        #expect(Elsewhere.key(in: Elsewhere.means(in: store, keys: keys)!, for: url("https://example.com/v1")) == "")
        #expect(Elsewhere.hold(secret, in: store, keys: keys))
        let means = Elsewhere.means(in: store, keys: keys)!
        #expect(Elsewhere.key(in: means, for: url("https://example.com/v1")) == secret && Elsewhere.key(in: means, for: url("https://example.com/v2")) == secret)
        for other in ["https://example.org/v1", "http://example.com/v1", "https://example.com:8443/v1", "http://localhost:11434/v1"] {
            #expect(Elsewhere.key(in: means, for: url(other)) == "", "\(other)")
        }
        #expect(Elsewhere.key(in: means, for: nil) == "" && Elsewhere.key(in: secret, for: url("https://example.com/v1")) == "")
    }

    /// Any program of the person can write the settings of another, and the keychain can refuse to delete.
    @Test func aKeyStaysWithItsAddressWhateverTheSettingsSay() {
        Elsewhere.move(to: url("https://example.com"), in: store, keys: keys)
        Elsewhere.hold(secret, in: store, keys: keys)
        store.set("https://example.org/v1", forKey: "other.host")
        #expect(Elsewhere.means(in: store, keys: keys) == "https://example.org/v1 ")
        store.set("https://example.com/v2", forKey: "other.host")
        #expect(Elsewhere.means(in: store, keys: keys) == "https://example.com/v2 \(secret)")
        store.removeObject(forKey: "other.host")
        #expect(!Elsewhere.hold(secret, in: store, keys: keys))
    }

    @Test func noProxyHearsWhatStaysNear() {
        for near in ["http://127.0.0.1:11434/v1", "http://localhost:1234/v1", "http://[::1]:8080/v1", "http://192.168.1.2/v1", "https://studio.local/v1"] {
            #expect(Channel.config(to: url(near)).connectionProxyDictionary?.isEmpty == true, "\(near)")
        }
        // For the internet, the one that the Mac uses is right.
        #expect(Channel.config(to: url("https://example.com/v1")).connectionProxyDictionary == nil && Channel.config(to: nil).connectionProxyDictionary == nil)
    }

    /// The address can be gone while the app still starts to think with it.
    @Test func withoutTheAddressItsKeyIsInNoError() async {
        let host = UserDefaults.standard.string(forKey: "other.host")
        defer { UserDefaults.standard.set(host, forKey: "other.host") }
        UserDefaults.standard.removeObject(forKey: "other.host")
        let session = Brain.other.session(with: "https://example.com/v1 \(secret)") {}
        var why: String?
        session.onClose = { why = $0 }
        session.start(arguments: [], environment: [:])
        for _ in 0..<40 where why == nil { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(why != nil && why?.contains(secret) == false && why?.contains("example.com") == false, "\(why ?? "nothing")")
        session.stop()
    }

    @Test func itSaysWhereTheWordsGo() {
        func goes(_ to: String, _ model: String = "m", sees: Bool = false) -> String { Elsewhere.goes(to: url(to), model: model, sees: sees) }
        #expect(goes("http://localhost:11434/v1") == "Your words go to Ollama on this Mac, and nothing leaves it.")
        #expect(goes("http://127.0.0.1:1234/v1", sees: true).hasPrefix("Your words and a picture of the screen go to LM Studio on this Mac, and nothing leaves it"))
        #expect(goes("http://localhost:8080/v1").contains("on this Mac, and nothing leaves it"))
        // Ollama passes these on.
        #expect(!goes("http://localhost:11434/v1", "gpt-oss:120b-cloud").contains("nothing leaves") && goes("http://localhost:11434/v1", "x:cloud").contains("internet"))
        #expect(goes("https://example.com:11434/v1", "x:cloud") == "Your words go to example.com:11434, the address that you gave.")
        #expect(goes("http://192.168.1.2:8000/v1").contains("others there could read along") && !goes("https://192.168.1.2/v1").contains("read along"))
        #expect(goes("https://example.com/v1") == "Your words go to example.com, the address that you gave.")
        #expect(Elsewhere.advice(for: url("http://localhost:11434/v1")) != nil && Elsewhere.advice(for: url("http://localhost:1234/v1")) == nil)
    }

    /// Fastdive speaks only the sentence with " go to " when somebody chooses another brain by voice.
    @Test func everyBrainHasASentenceToSpeak() {
        func spoken(_ goes: String) -> String? {
            let all = goes.components(separatedBy: ". ").filter { $0.contains(" go to ") }
            return all.count == 1 ? all[0] : nil
        }
        for brain in Brain.allCases {
            #expect(spoken(brain.goes)?.hasPrefix("Your words") == true, "\(brain): \(brain.goes)")
            if let company = brain.company, brain != .other { #expect(spoken(brain.goes)?.contains(" go to \(company.name)") == true) }
        }
        #expect(spoken(Brain.deepseek.goes)?.contains("DeepSeek, in China") == true && spoken(Brain.openrouter.goes)?.contains("a company that runs the model") == true)
        for address in ["http://localhost:11434/v1", "http://127.0.0.1:1234/v1", "http://localhost:8080/v1", "http://192.168.1.2:8000/v1", "https://studio.local/v1", "https://api.example.com/v1"] {
            for model in ["m", "m:cloud"] {
                let said = spoken(Elsewhere.goes(to: url(address), model: model, sees: true))
                // The name of a model on this Mac has to come with that promise.
                #expect(said?.hasPrefix("Your words and a picture of the screen go to ") == true && said?.contains("on this Mac") == said?.contains("nothing leaves it"), "\(address)")
            }
        }
        #expect(spoken(Elsewhere.goes(to: nil, model: "", sees: true)) != nil)
    }

    // MARK: Asking

    @Test func anAddressTellsItsModels() async throws {
        let mock = try await Mock()
        mock.page("GET /v1/models", #"{"object":"list","data":[{"id":"small","object":"model"},{"id":"big"},{"object":"model"}]}"#)
        let found = await Elsewhere.ask(mock.url, key: secret)
        #expect(found.wrong == nil && found.models == [Model("small", "small", sees: false), Model("big", "big", sees: false)])
        #expect(mock.all.map(\.line) == ["GET /v1/models HTTP/1.1"] && mock.all[0].headers["authorization"] == "Bearer \(secret)")
        // Without a key there is no empty one.
        _ = await Elsewhere.ask(mock.url)
        #expect(mock.all.count == 2 && mock.all[1].headers["authorization"] == nil)
        // The key of a company goes nowhere else, and one with odd letters goes nowhere at all.
        #expect(await Elsewhere.ask(mock.url, key: "sk-ant-abc").wrong == "This is a key for Claude API, so it only goes there.")
        #expect(await Elsewhere.ask(mock.url, key: "a b").wrong?.contains("does not accept this key") == true)
        #expect(await Elsewhere.ask(url("http://example.com"), key: secret).wrong?.contains("https://") == true)
        #expect(mock.all.count == 2)
    }

    @Test func anAddressThatDoesNotWorkSaysWhy() async throws {
        let mock = try await Mock([.head(400), .send(#"{"error":{"message":"messages is missing"}}"#)], [.head(404), .send("no")])
        mock.page("GET /v1/models", #"{"error":{"message":"\#(secret)"}}"#, status: 401)
        let refused = await Elsewhere.ask(mock.url, key: secret).wrong
        #expect(refused?.contains("does not accept this key") == true && refused?.contains(secret) == false)
        // Some have no list of models. An empty request shows whether they are there.
        mock.page("GET /v1/models", "no", status: 404)
        let silent = await Elsewhere.ask(mock.url)
        #expect(silent.models.isEmpty && silent.wrong == nil && mock.requests[0].line == "POST /v1/chat/completions HTTP/1.1")
        #expect(await Elsewhere.ask(mock.url).wrong?.contains("Look at the end of the address") == true)
        // Port 9 is for throwing things away, and nothing listens there.
        #expect(await Elsewhere.ask(url("http://127.0.0.1:9")).wrong == "Nothing answers at 127.0.0.1:9. Does it run?")
    }

    /// A program on this Mac that was closed since. That is no trouble with the connection.
    @Test func oneThatDoesNotRunSaysSo() async throws {
        var company = Company.deepseek
        company.host = url("http://127.0.0.1:9/v1")
        #expect(await Play(Chat(company, model: "m")).finish("hi")?.text == "Nothing answers at DeepSeek. Does it run?")
        #expect(Chat(.deepseek, model: "m").trouble(Channel.Answer(status: 0, body: Data(), error: URLError(.cannotConnectToHost))) == .broken)
    }

    /// No answer can send a key to another place, neither here nor in the free question of a company.
    @Test func aRedirectIsNotFollowed() async throws {
        let (mock, other) = (try await Mock(), try await Mock())
        for status in [301, 302, 307, 308] {
            mock.page("GET /v1/models", "", status: status, to: other.url.appending(path: "v1/models"))
            #expect(await Elsewhere.ask(mock.url, key: secret).wrong != nil)
            for provider in [Anthropic(), Google(), OpenAI(), Chat(.deepseek, model: "deepseek-flash")] as [Provider] {
                let channel = Channel()
                defer { channel.close() }
                var request = provider.request(provider.about, key: secret)
                request.url = mock.url.appending(path: "v1/models")
                let answer = await withCheckedContinuation { done in channel.send(request) { done.resume(returning: $0) } }
                #expect(answer.status == status, "\(provider.name)")
            }
        }
        #expect(mock.all.count == 20 && other.all.isEmpty)
    }

    @Test func programsOnThisMacAreFound() async throws {
        let ollama = try await Mock([.head(200), .send(#"{"capabilities":["completion","tools","vision"]}"#)], [.head(200), .send(#"{"capabilities":["completion"]}"#)],
                                    [.head(200), .send(#"{"capabilities":["completion","tools"]}"#)], [.head(200), .send(#"{"capabilities":["tools","vision"]}"#)])
        ollama.page("GET /api/tags", #"{"models":[{"name":"seer:9b"},{"name":"old:1b"},{"name":"hand:4b"},{"name":"mine","remote_model":"big","remote_host":"https://ollama.com"},{"name":"big:cloud","remote_model":"big","remote_host":"https://ollama.com"}]}"#)
        let studio = try await Mock()
        studio.page("GET /api/v1/models", #"{"models":[{"type":"llm","key":"a/b","display_name":"B","capabilities":{"vision":true,"trained_for_tool_use":true}},{"type":"llm","key":"c","display_name":"C","capabilities":{"vision":false,"trained_for_tool_use":false}},{"type":"embedding","key":"e","display_name":"E"}]}"#)
        let found = await Elsewhere.near([("Ollama", ollama.url.appending(path: "v1")), ("LM Studio", studio.url.appending(path: "v1")), ("LM Studio", url("http://127.0.0.1:9/v1"))])
        #expect(found.map(\.name) == ["Ollama", "LM Studio"])
        // Fastdive needs a model that can use tools.
        // And it can't promise that nothing leaves this Mac for one that runs elsewhere under a name of its own.
        #expect(found.first?.models == [Model("seer:9b", "seer:9b"), Model("hand:4b", "hand:4b", sees: false), Model("big:cloud", "big:cloud")])
        #expect(ollama.requests.map { $0.line } == Array(repeating: "POST /api/show HTTP/1.1", count: 4) && ollama.requests.map { $0.body["model"].string } == ["seer:9b", "old:1b", "hand:4b", "big:cloud"])
        #expect(found.last?.models == [Model("a/b", "B")])
        #expect((ollama.all + studio.all).allSatisfy { $0.headers["authorization"] == nil })
    }

    /// A model on a Mac can take long before it says anything, and a silent company can not.
    @Test func eachMayBeSilentForItsOwnTime() async throws {
        var company = Company.deepseek
        #expect(Chat(company, model: "").request(company.about, key: "").timeoutInterval == 20)
        let mock = try await Mock([.head(200), .send(Side.chat.sse(Side.chat.piece(#"{"content":"Well"}"#))), .wait(4)])
        (company.host, company.patience) = (mock.url, 1)
        let play = Play(Chat(company, model: "deepseek-flash")), start = Date()
        play.ask("hi")
        #expect(await play.until { play.done != nil } && -start.timeIntervalSinceNow < 3.5)
        #expect(mock.requests[0].headers["authorization"] == "Bearer \(secret)")
    }
}
