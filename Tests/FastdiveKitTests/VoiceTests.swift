import AVFoundation
@testable import FastdiveKit
import Foundation
import Testing

/// What came of a sentence, and when.
@MainActor
private final class Take {
    var sound: [Float] = []
    var first: Date?
    /// Nil until the end came. Then what was wrong, if anything.
    var end: Trouble??
    var ends = 0
    var stop = {}
    private let speaker: Speaker

    init(_ speaker: Speaker, _ text: String, first: Bool = true) {
        self.speaker = speaker
        stop = speaker.speak(text, first: first) { [self] in
            self.first = self.first ?? Date()
            sound += $0
        } end: { [self] in
            end = .some($0)
            ends += 1
        }
    }
}

/// Waits until something is so, for some seconds.
@MainActor
private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
    let last = Date() + seconds
    while !so() {
        if Date() > last { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

private let wave = (0..<999).map { Int16(truncatingIfNeeded: $0 * 61 - 30000) }
private let floats = wave.map { Float($0) / 32768 }

@MainActor
@Suite(.serialized)
struct VoiceTests {
    @Test(arguments: [1, 2, 3, 7, 480, 5000])
    func soundIsWholeHoweverItIsCut(_ size: Int) {
        var samples = Samples()
        #expect(pieces(pcm(wave), size).flatMap { samples.read($0) } == floats)
    }

    // MARK: OpenAI

    /// Answers as the Realtime API does. The sound of a text that has `slow` in it takes its time.
    private func openAI(_ then: @escaping @Sendable (Studio.Visit, String, String) -> Void) async throws -> (Studio, OpenAISpeaker) {
        let studio = try await Studio { visit, event in
            let n = event["response"]["metadata"]["n"].string
            guard event["type"].string == "response.create" else { return }
            visit.send(["type": "response.created", "response": ["id": .text("resp_\(n)"), "metadata": ["n": .text(n)]]])
            then(visit, "resp_\(n)", n)
        }
        return (studio, OpenAISpeaker(key: "test-key", voice: "marin", host: studio.url("ws")))
    }

    private nonisolated static func delta(_ id: String, _ piece: String) -> JSON { ["type": "response.output_audio.delta", "response_id": .text(id), "delta": .text(piece)] }
    private nonisolated static func done(_ id: String, _ n: String, _ status: String = "completed", _ code: String = "") -> JSON {
        ["type": "response.done", "response": ["id": .text(id), "metadata": ["n": .text(n)], "status": .text(status), "status_details": ["error": ["code": .text(code)]]]]
    }

    @Test func openAIReadsOutAndSoundComesBeforeTheEnd() async throws {
        let (studio, speaker) = try await openAI { visit, id, n in
            for (i, piece) in pieces(pcm(wave), 501).enumerated() { visit.send(Self.delta(id, piece), after: i == 0 ? 0 : 0.4) }
            visit.send(Self.done(id, n), after: 0.5)
        }
        speaker.warm()
        let take = Take(speaker, "Hello <laugh> there.")
        #expect(await soon { take.first != nil } && take.end == nil && take.sound.count == 250)
        #expect(await soon { take.end != nil })
        #expect(take.end == .some(nil) && take.sound == floats)
        // The next one goes over the same connection.
        let next = Take(speaker, "And more.")
        #expect(await soon { next.end != nil } && next.sound == floats)

        #expect(studio.visits.count == 1)
        let visit = studio.visits[0]
        #expect(visit.line == "GET /v1/realtime?model=gpt-realtime-2.1-mini HTTP/1.1" && visit.headers["authorization"] == "Bearer test-key")
        let audio = visit.got[0]["session"]["audio"]
        #expect(visit.got[0]["type"].string == "session.update" && audio["output"]["voice"].string == "marin" && audio["output"]["format"]["rate"].int == 24000)
        let ask = visit.got[1]["response"]
        #expect(ask["conversation"].string == "none" && ask["instructions"].string.hasSuffix("\n\nHello laugh there."))
        #expect(visit.got.count == 3)
    }

    @Test func openAIStopsASentenceAlsoBeforeItHasAName() async throws {
        let (studio, speaker) = try await openAI { visit, id, n in visit.send(Self.delta(id, pieces(pcm(wave), 5000)[0])) }
        let take = Take(speaker, "One.")
        #expect(await soon { take.first != nil })
        take.stop()
        let early = Take(speaker, "Two.")
        early.stop()
        let cancels = { studio.visits[0].got.filter { $0["type"].string == "response.cancel" }.map { $0["response_id"].string } }
        #expect(await soon { cancels() == ["resp_1", "resp_2"] })
        #expect(take.ends == 0 && early.sound.isEmpty && early.ends == 0)
    }

    @Test func openAISaysWhatIsWrong() async throws {
        let (one, broke) = try await openAI { visit, id, n in visit.send(Self.done(id, n, "failed", "insufficient_quota")) }
        var take = Take(broke, "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.money))
        let (two, wrong) = try await openAI { visit, _, n in visit.send(["type": "error", "error": ["code": "invalid_value", "event_id": .text(n)]]) }
        take = Take(wrong, "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.odd("invalid_value")))
        let shut = try await Studio(status: 401) { _, _ in }
        take = Take(OpenAISpeaker(key: "x", voice: "marin", host: shut.url("ws")), "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.key))
        let (three, lost) = try await openAI { visit, _, _ in visit.drop() }
        take = Take(lost, "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.broken) && take.ends == 1)
        // The next sentence gets a new connection.
        take = Take(lost, "Two.")
        #expect(await soon { take.end != nil } && take.ends == 1)
        #expect([one, two, shut, three].map(\.visits.count) == [1, 1, 1, 2])
    }

    // MARK: Google

    private nonisolated static func step(_ piece: String) -> JSON { ["event_type": "step.delta", "delta": ["type": "audio", "data": .text(piece)]] }

    @Test func googleSoundsBeforeTheEndAndStops() async throws {
        let studio = try await Studio { visit, body in
            guard visit.line.hasPrefix("POST") else { return visit.end() }
            for (i, piece) in pieces(pcm(wave), 667).enumerated() { visit.send(Self.step(piece), after: i == 0 ? 0 : 0.3) }
            if body["input"].items[0]["content"].items[0]["text"].string == "Hello." { visit.end(after: 0.4) }
        }
        let speaker = GoogleSpeaker(key: "test-key", voice: "Sulafat", google: Google(host: studio.url("http")))
        let take = Take(speaker, "Hello.")
        #expect(await soon { take.first != nil } && take.end == nil && take.sound.count == 333)
        #expect(await soon { take.end != nil } && take.end == .some(nil) && take.sound == floats)
        let visit = studio.visits[0], body = visit.got[0]
        #expect(visit.line == "POST /v1beta/interactions HTTP/1.1" && visit.headers["x-goog-api-key"] == "test-key")
        #expect(body["model"].string == "gemini-3.8-flash-lite-tts" && body["store"].bool == false && body["stream"].bool == true)
        #expect(body["response_format"]["mime_type"].string == "audio/l16" && body["generation_config"]["speech_config"].items[0]["voice"].string == "Sulafat")

        let long = Take(speaker, "This one never ends.")
        #expect(await soon { long.first != nil })
        long.stop()
        #expect(await soon { studio.visits.last!.gone } && long.ends == 0)
    }

    @Test func googleSaysWhatIsWrong() async throws {
        let studio = try await Studio { visit, _ in
            visit.send(["event_type": "error", "error": ["code": "quota_exceeded"]])
            visit.end()
        }
        var take = Take(GoogleSpeaker(key: "x", voice: "Kore", google: Google(host: studio.url("http"))), "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.day))
        let shut = try await Studio(status: 402) { _, _ in }
        take = Take(GoogleSpeaker(key: "x", voice: "Kore", google: Google(host: shut.url("http"))), "One.")
        #expect(await soon { take.end != nil } && take.end == .some(.money))
    }

    // MARK: ElevenLabs

    @Test func elevenHasAConnectionReadyForEachSentence() async throws {
        let studio = try await Studio { visit, message in
            guard message["close_socket"].bool == true else { return }
            for (i, piece) in pieces(pcm(wave), 333).enumerated() { visit.send(["audio": .text(piece)], after: i == 0 ? 0 : 0.3) }
            visit.send(["is_final": true], after: 0.4)
        }
        let speaker = ElevenSpeaker(key: "test-key", voice: "someone", host: studio.url("ws"))
        speaker.warm()
        #expect(await soon { studio.visits.first?.got.count == 1 })
        let one = Take(speaker, "One."), two = Take(speaker, "Two.")
        #expect(await soon { one.first != nil && two.first != nil } && one.end == nil && one.sound.count == 166)
        #expect(await soon { one.end != nil && two.end != nil } && one.sound == floats && two.sound == floats && one.end == .some(nil))
        // Two sentences, and one that waits.
        #expect(await soon { studio.visits.count == 3 })
        let visit = studio.visits[0]
        #expect(visit.line == "GET /v1/text-to-dialogue/stream-input?model_id=eleven_v4_turbo&output_format=pcm_24000 HTTP/1.1" && visit.headers["xi-api-key"] == "test-key")
        #expect(visit.got[0]["voices"].items[0].string == "someone" && visit.got[1]["inputs"].items[0]["text"].string == "One.")
    }

    @Test func elevenStopsAndSaysWhatIsWrong() async throws {
        let studio = try await Studio { visit, message in
            let text = message["inputs"].items.first?["text"].string
            if text == "Long." { visit.send(["audio": .text(pieces(pcm(wave), 5000)[0])]) }
            if text == "Bad." { visit.send(["error": "insufficient_credits", "message": "x", "code": 1008]) }
        }
        let speaker = ElevenSpeaker(key: "x", voice: "someone", host: studio.url("ws"))
        let long = Take(speaker, "Long.")
        #expect(await soon { long.first != nil })
        long.stop()
        // The connection of this sentence and the one for the next were opened together, and either
        // can arrive first. Only the one that waits stays open.
        let spoken = { studio.visits.first { $0.got.contains { !$0["inputs"].items.isEmpty } } }
        #expect(await soon { spoken()?.gone == true } && long.ends == 0)
        #expect(await soon { studio.visits.count == 2 && studio.visits.filter { !$0.gone }.count == 1 })
        let bad = Take(speaker, "Bad.")
        #expect(await soon { bad.end != nil } && bad.end == .some(.money) && bad.ends == 1)
    }

    // MARK: Keys

    @Test func aKeyIsTriedForFree() async throws {
        let mock = try await Mock()
        mock.page("gpt-realtime-2.1-mini", "{}")
        mock.page("bad", #"{"detail":{"code":"invalid_api_key"}}"#, status: 401)
        mock.page("limited", #"{"detail":{"code":"insufficient_permissions"}}"#, status: 403)
        #expect(await Tongue.openai.ask("v1/models/\(OpenAISpeaker.model)", key: "k", host: mock.url).trouble == nil)
        #expect(await Tongue.elevenlabs.ask("bad", key: "k", host: mock.url).trouble == .key)
        #expect(await Tongue.elevenlabs.ask("limited", key: "k", host: mock.url).trouble == .shut)
        #expect(mock.all[0].headers["authorization"] == "Bearer k" && mock.all[1].headers["xi-api-key"] == "k")
        #expect(await Tongue.openai.test("with a space") == "OpenAI does not accept this key.")
        // A key of another company stays here, whichever voice is chosen.
        for (key, owner) in [("sk-ant-planted", "Claude"), ("sk-or-planted", "OpenRouter"), ("gsk_planted", "Groq"), ("sk-proj-planted", "OpenAI"), ("sk_planted", "ElevenLabs")] {
            for tongue in Tongue.allCases where tongue.needsKey && tongue != Tongue.whose(key) {
                let wrong = await tongue.test(key)
                #expect(wrong?.hasPrefix("This is a key for \(owner)") == true, "\(tongue) \(key): \(wrong ?? "")")
            }
        }
        #expect(await Brain.deepseek.test("sk_planted") == "This is a key for ElevenLabs, so it only goes there.")
    }

    /// A key to think with, pasted where the key for the voice goes. It is told before anything is sent.
    @Test func aKeyOfAnotherCompanyStaysHere() async {
        for (key, brain) in [("sk-ant-1", Brain.claude), ("gsk_1", .groq), ("xai-1", .xai), ("sk-or-v1-1", .openrouter)] {
            for tongue in [Tongue.openai, .google, .elevenlabs] { #expect(await tongue.test(key) == "This is a key for \(brain.name), so it only goes there.") }
        }
    }

    @Test func aKeyTellsWhoseVoiceItIsFor() {
        #expect(Tongue.whose("sk-proj-abc") == .openai)
        #expect(Tongue.whose("AIzaabc") == .google)
        #expect(Tongue.whose("sk_abc") == .elevenlabs)
        // Claude has no voice, and others also begin theirs with sk-.
        for key in ["sk-ant-abc", "sk-abc", "abc", ""] { #expect(Tongue.whose(key) == nil) }
    }

    @Test func everyVoiceModelHasADefaultVoiceAndSaysWhereWordsGo() {
        for tongue in Tongue.allCases where tongue.needsKey {
            #expect(!tongue.voices.isEmpty && Set(tongue.voices.map(\.id)).count == tongue.voices.count)
            #expect(tongue.goes.contains(tongue.name) && tongue.goes.contains("You pay") && tongue.page != nil)
        }
    }

    // MARK: Female and male

    @Test func everyCompanyThatSaysItHasBoth() {
        let labels = Tongue.labels
        defer { Tongue.labels = labels }
        Tongue.labels = [:]
        for tongue in Tongue.allCases where tongue != .openai {
            let all = tongue.voices.map { tongue.gender(of: $0.id) }
            #expect(!all.contains(nil) && all.contains(.female) && all.contains(.male), "\(tongue)")
        }
        // The names say it too, and they come from those who made the voices.
        for voice in Tongue.natural.voices { #expect(voice.name.hasPrefix(Tongue.natural.gender(of: voice.id)!.name)) }
        #expect(Tongue.google.voices.filter { Tongue.google.gender(of: $0.id) == .female }.map(\.id) == ["Sulafat", "Vindemiatrix", "Achernar", "Callirrhoe", "Aoede", "Despina", "Gacrux", "Kore"])
        // OpenAI says nothing about it, so neither does Fastdive.
        #expect(Tongue.openai.voices.allSatisfy { Tongue.openai.gender(of: $0.id) == nil } && Tongue.openai.voice(.female) == nil)
        for tongue in Tongue.allCases { #expect(tongue.gender(of: "nobody") == nil) }
    }

    @Test func aVoiceHasANameAndACharacter() {
        #expect(Tongue.natural.parts(of: "Male, clear and confident") == ("Clear and confident", ""))
        #expect(Tongue.google.parts(of: "Sulafat, warm") == ("Sulafat", "Warm") && Tongue.openai.parts(of: "Marin") == ("Marin", ""))
    }

    @Test func elevenLabsTellsHowVoicesSound() async throws {
        let labels = Tongue.labels
        defer { Tongue.labels = labels }
        let mock = try await Mock()
        mock.page("voice_type=non-default", #"{"voices":[{"voice_id":"a","name":"Grandma","labels":{"gender":"female"}},{"voice_id":"b","name":"Robot","labels":{"gender":"neutral"}},{"voice_id":"c","name":"Old","labels":{}}]}"#)
        mock.page("voice_ids=\(Tongue.elevenlabs.voices.last!.id)", #"{"voices":[{"voice_id":"6WwXjDDEMyNmFG95zycZ","name":"Eldrin","labels":{"gender":"female"}}]}"#)
        #expect(await Tongue.elevenlabs.saved(key: "k", host: mock.url).map(\.name) == ["Grandma", "Robot", "Old"])
        #expect(["a", "b", "c"].map(Tongue.elevenlabs.gender) == [.female, nil, nil])
        // What it says about the voice itself counts more than what Fastdive knows.
        #expect(Tongue.elevenlabs.gender(of: "6WwXjDDEMyNmFG95zycZ") == .female && Tongue.elevenlabs.gender(of: "OZ0L6eISlOejga3XjDFt") == .female)
        #expect(mock.all.count == 2 && mock.all.allSatisfy { $0.headers["xi-api-key"] == "k" })
        // Without an answer, it keeps what it knew.
        #expect(await Tongue.elevenlabs.saved(key: "k", host: URL(string: "http://127.0.0.1:1")!).isEmpty && Tongue.elevenlabs.gender(of: "a") == .female)
    }

    /// Who has a voice already keeps it, and so does who never chose.
    @Test func anUpdateChangesNobodysVoice() {
        let keys = ["voice"] + Tongue.allCases.flatMap { t in ["voice.\(t.rawValue)", "voice.\(t.rawValue).female", "voice.\(t.rawValue).male"] }
        let before = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in before { value.map { UserDefaults.standard.set($0, forKey: key) } ?? UserDefaults.standard.removeObject(forKey: key) } }
        keys.forEach(UserDefaults.standard.removeObject)
        #expect(Tongue.chosen == .natural && Tongue.allCases.map(\.voice) == ["M1", "marin", "Sulafat", "OZ0L6eISlOejga3XjDFt"])
        #expect(Tongue.natural.voice(.male) == "M1" && Tongue.natural.voice(.female) == "F2")
        UserDefaults.standard.set("M5", forKey: "voice.natural")
        UserDefaults.standard.set("my own", forKey: "voice.elevenlabs")
        #expect(Tongue.natural.voice == "M5" && Tongue.elevenlabs.voice == "my own")
        // The one from before the update is there again after a look at the other side.
        Tongue.natural.voice = Tongue.natural.voice(.female)!
        #expect(Tongue.natural.voice == "F2" && Tongue.natural.voice(.male) == "M5")
    }
}
