import AppKit
@testable import Fastdive
@testable import FastdiveKit
import SwiftUI
import Testing

/// Somebody who asks by text or in a call.
private final class Far: Caller {
    var said: [String] = []
    func says(_ text: String) { said.append(text) }
    func asks(_ question: String, _ detail: String, grave: Bool) {}
    func ends(_ text: String) { said.append(text) }
}

/// The settings that these tests change, as they were before.
private final class Before {
    private static let keys = ["brain", "aloud", "pace", "voice", "voice.labels"] + Tongue.allCases.flatMap { t in ["voice.\(t.rawValue)", "voice.\(t.rawValue).female", "voice.\(t.rawValue).male"] }
    private let all = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
    init() { Self.keys.forEach(UserDefaults.standard.removeObject) }
    deinit { for (key, value) in all { value.map { UserDefaults.standard.set($0, forKey: key) } ?? UserDefaults.standard.removeObject(forKey: key) } }
}

private extension Speaks {
    /// One without a mouth and without keys, or with one that is not real.
    static func trial(key: Bool = false, saved: [(id: String, name: String)] = []) -> Speaks {
        let new = Speaks()
        (new.wake, new.find, new.saved) = ({}, { key ? $0.own : nil }, { _ in saved })
        new.look()
        return new
    }
}

@MainActor
@Suite(.serialized)
struct SpokenSettingsTests {
    private final class Panel { var shown: [Controls.Pane?] = [] }

    private let before = Before()
    private let mac = Trial()
    private let dive: Dive
    private let speaks: Speaks
    private let panel = Panel()
    private let spoken: SpokenSettings
    /// These can be used.
    private nonisolated static let ready: Set<Brain> = [.code, .codex, .openai]

    init() {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always, dive.aloud) = (false, true, false, false, true, true)
        speaks = .trial()
        spoken = SpokenSettings(dive, speaks: speaks, state: { Self.ready.contains($0) ? .ready : .missing }) { [panel] in panel.shown.append($0) }
        dive.connect()
    }

    private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func hear(_ text: String) {
        dive.voice.began = Date()
        let words = text.split(separator: " ")
        for i in words.indices { dive.voice.onWords?(words[...i].joined(separator: " ")) }
        dive.voice.onEnd?(text)
    }

    // MARK: What the words mean

    @Test(arguments: [
        "use a female voice", "Use a female voice.", "please use the female voice", "Can you use a female voice?", "switch to a female voice", "Speak with a female voice now.", "talk in a woman's voice", "female voice", "a female voice please",
        "change your voice to a female voice", "change your voice to female", "make your voice female", "I want a female voice", "I’d like a female voice", "could you speak in a female voice please", "speak like a woman", "use a lady's voice",
        "give me a female voice", "female voice use karo", "female voice me bolo", "female voice lagao yaar", "ladki ki awaaz mein bolo", "mahila ki awaaz use karo", "aurat ki awaaz mein baat karo", "apni awaaz female kar do", "mujhe female voice chahiye",
        "female wali awaaz lagao", "महिला की आवाज़ में बोलो", "महिला की आवाज़ में बोलो।", "लड़की की आवाज़ लगाओ", "औरत की आवाज़ में बात करो", "female आवाज़ लगाओ", "फीमेल वॉइस लगाओ", "अपनी आवाज़ female कर दो",
    ])
    func femaleVoice(_ text: String) { #expect(Setting.read(text) == .voice(.female), "\(Talk.shown(text, to: "a"))") }

    @Test(arguments: [
        "use a male voice", "Use a mail voice.", "switch to a male voice", "speak with a man's voice", "male voice", "change to a male voice", "set your voice to male", "I want a male voice", "go back to a male voice", "switch back to the male voice",
        "talk like a man", "use a guy's voice", "male voice lagao", "male voice karo", "mard ki awaaz mein bolo", "ladke ki awaaz me bolo", "purush ki awaaz use karo", "apni awaaz male karo", "पुरुष की आवाज़ में बोलो", "मर्द की आवाज़ लगाओ",
        "लड़के की आवाज़ में बोलो", "मेल वॉइस लगाओ",
    ])
    func maleVoice(_ text: String) { #expect(Setting.read(text) == .voice(.male), "\(Talk.shown(text, to: "a"))") }

    @Test(arguments: [
        "another voice", "use another voice", "Try a different voice.", "next voice", "change your voice", "switch voices", "Can you use a different voice?", "speak with another voice", "awaaz badlo", "apni awaaz badlo", "voice change karo",
        "dusri awaaz lagao", "koi aur awaaz lagao", "doosri awaaz mein bolo", "अपनी आवाज़ बदलो", "दूसरी आवाज़ लगाओ", "आवाज़ बदल दो",
    ])
    func anotherVoice(_ text: String) { #expect(Setting.read(text) == .next(nil), "\(Talk.shown(text, to: "a"))") }

    @Test func anotherOfAKind() {
        #expect(Setting.read("use another female voice") == .next(.female))
        #expect(Setting.read("try a different male voice") == .next(.male))
        #expect(Setting.read("dusri female awaaz lagao") == .next(.female))
    }

    @Test(arguments: ["open the control panel", "Open control panel.", "show me the control panel", "control panel", "open settings", "open your settings", "settings", "show me your settings", "control panel kholo", "settings kholo", "settings khol do",
                      "सेटिंग्स खोलो", "control panel खोलो"])
    func thePanel(_ text: String) { #expect(Setting.read(text) == .panel, "\(Talk.shown(text, to: "a"))") }

    @Test(arguments: [
        ("think with Codex", [.codex]), ("Think with codex now.", [.codex]), ("use Codex", [.codex]), ("switch to Codex", [.codex]), ("switch to Claude Code", [.code]), ("switch to cloud code", [.code]), ("switch back to Claude Code", [.code]),
        ("use OpenAI", [.openai]), ("use Open AI", [.openai]), ("Use open AI please.", [.openai]), ("can you use OpenAI?", [.openai]), ("think with Gemini", [.gemini]), ("think with Google", [.gemini]), ("switch to Google Gemini", [.gemini]),
        ("use DeepSeek", [.deepseek]), ("use deep seek", [.deepseek]), ("think with Together AI", [.together]), ("use OpenRouter", [.openrouter]), ("use Groq", [.groq]), ("think with Grok", [.xai, .groq]), ("use Mistral", [.mistral]), ("use xAI", [.xai]),
        ("think with Fireworks", [.fireworks]), ("use Cerebras", [.cerebras]), ("use my own model", [.other]), ("think with Claude", [.code, .claude]), ("use the Claude API", [.claude]), ("use Anthropic", [.claude]),
        ("switch your brain to Codex", [.codex]), ("Codex se socho", [.codex]), ("OpenAI use karo", [.openai]), ("Claude Code ke saath socho", [.code]), ("Codex से सोचो", [.codex]), ("OpenAI इस्तेमाल करो", [.openai]),
    ] as [(String, [Brain])])
    func whatItThinksWith(_ text: String, _ all: [Brain]) { #expect(Setting.read(text) == .brain(all), "\(Talk.shown(text, to: "a"))") }

    /// They only mention it, or want something else.
    private nonisolated static let talk = [
        "", "voice", "female", "the female voice in this song is great", "I like the female voice", "is that a female voice", "do you have a female voice?", "why do you use a female voice", "don’t use a female voice", "never use a male voice again",
        "use a female voice?", "she has a male voice", "the male voice was better", "use a female voice in the video", "find a female voice actor", "send a voice message", "open voice mail", "check my voice mail", "use voice mail", "mail", "the voice changed",
        "change the voice memo to private", "voice memos", "record another voice memo", "her voice is another thing", "I heard another voice", "choose female", "select female voice in the list", "write use a female voice", "search for a female voice", "speak louder",
        "a man with a voice", "talk to the woman", "talk like a pirate", "you have a female voice", "you should use a female voice", "ladki ki awaaz achhi hai", "ye female voice kiski hai", "female voice kaisi hai", "us ladki ki awaaz sunao", "gaane mein female awaaz hai",
        "इस गाने में लड़की की आवाज़ अच्छी है", "यह किसकी आवाज़ है", "आवाज़ कम करो", "awaaz kam karo", "awaaz band karo", "volume badhao", "awaaz badal gayi", "दूसरी तस्वीर लगाओ",
        "open settings in Safari", "open the settings of Notes", "open System Settings", "open Wi-Fi settings", "open focus mode settings", "change the settings", "what is a control panel", "the control panel is broken", "open the control panel of the router",
        "search the control panel", "settings mein jao aur wifi band karo", "Safari ki settings kholo", "सेटिंग्स में वाईफाई बंद करो", "close settings",
        "is Codex better than Claude Code?", "Codex is better than Claude Code", "use Codex?", "ask Codex to fix it", "use Codex to fix the bug", "use OpenAI in the title", "open OpenAI", "go to OpenAI", "open Claude Code", "start Codex", "use Google", "google it",
        "search with Google", "I think with Codex it works", "think about Codex", "think with me", "think", "use Claude Code for this folder", "tell Claude Code to stop", "what is OpenAI", "write to OpenAI", "do you think with Codex?", "what do you think with", "stop using OpenAI",
        "don’t think with Codex", "never switch to OpenAI", "switch to Safari", "switch to the Gemini tab", "Codex kya hai", "Codex kholo", "Claude Code ko bolo ki ruke", "OpenAI achha hai", "Codex क्या है", "yes", "no", "yes use it", "go ahead", "send it",
        "compare OpenAI and Gemini", "use OpenAI and Gemini", "use OpenAI or Codex", "switch to dark mode", "switch to Claude Code and fix the bug", "use a female voice and open Safari",
    ]

    @Test(arguments: talk) func onlyTalkingAboutItChangesNothing(_ text: String) { #expect(Setting.read(text) == nil, "\(Talk.shown(text, to: "a"))") }

    @Test func withoutItsNameWhatItThinksWithStays() {
        for text in ["use OpenAI", "switch to Claude Code", "think with Codex", "open settings", "settings"] { #expect(Setting.read(text, called: false) == nil) }
        #expect(Setting.read("open the control panel", called: false) == .panel)
    }

    @Test func switchToIsTheAppOfThatName() {
        let apps = ["Codex", "Claude", "Safari"]
        #expect(Setting.read("switch to Codex", apps: apps) == nil && Setting.read("switch to Claude", apps: apps) == nil)
        #expect(Setting.read("think with Codex", apps: apps) == .brain([.codex]) && Setting.read("switch to Claude Code", apps: apps) == .brain([.code]))
    }

    // MARK: The pace

    @Test(arguments: [
        ("work faster", .faster(1)), ("Can you work a bit faster?", .faster(1)), ("faster", .faster(1)), ("go faster please", .faster(1)), ("speed up", .faster(1)), ("hurry up", .faster(1)), ("tez karo", .faster(1)), ("thoda tez kaam karo", .faster(1)),
        ("aur tez", .faster(1)), ("jaldi karo", .faster(1)), ("speed badhao", .faster(1)), ("तेज़ करो", .faster(1)), ("थोड़ा तेज़ काम करो", .faster(1)), ("जल्दी करो", .faster(1)), ("work fast", .pace(.fast)), ("as fast as you can", .pace(.fast)), ("full speed", .pace(.fast)),
        ("set your pace to fast", .pace(.fast)), ("fast mode", .pace(.fast)), ("slow down", .faster(-1)), ("Slower.", .faster(-1)), ("work a little slower", .faster(-1)), ("not so fast", .faster(-1)), ("dheere karo", .faster(-1)), ("thoda dheere chalo", .faster(-1)),
        ("aaram se karo", .faster(-1)), ("speed kam karo", .faster(-1)), ("धीरे करो", .faster(-1)), ("थोड़ा धीरे काम करो", .faster(-1)), ("आराम से करो", .faster(-1)), ("slow down so I can follow", .pace(.calm)), ("Slow down a bit so that I can see what you’re doing.", .pace(.calm)),
        ("work slowly", .pace(.calm)), ("I can’t follow you", .pace(.calm)), ("you’re too fast", .pace(.calm)), ("dheere karo taaki main follow kar sakun", .pace(.calm)), ("धीरे करो ताकि मैं देख सकूँ", .pace(.calm)), ("calm mode", .pace(.calm)), ("set the speed to calm", .pace(.calm)),
        ("normal speed", .pace(.balanced)), ("go back to your normal speed", .pace(.balanced)), ("work at the usual pace", .pace(.balanced)), ("work normally again", .pace(.balanced)), ("normal speed se karo", .pace(.balanced)), ("speed normal kar do", .pace(.balanced)),
        ("नॉर्मल स्पीड से करो", .pace(.balanced)), ("balanced pace", .pace(.balanced)),
    ] as [(String, Setting)])
    func thePace(_ text: String, _ want: Setting) { #expect(Setting.read(text) == want, "\(Talk.shown(text, to: "a"))") }

    /// In a talk, these can be about a video. People also say them to each other.
    @Test func withoutItsNameOnlyItsOwnWorkGetsFaster() {
        for (text, talking, working) in [
            ("work faster", .faster(1), .faster(1)), ("slow down so I can follow", .pace(.calm), .pace(.calm)), ("work at normal speed", .pace(.balanced), .pace(.balanced)), ("faster", nil, .faster(1)), ("slower", nil, .faster(-1)), ("slow down", nil, .faster(-1)),
            ("normal speed", nil, .pace(.balanced)), ("tez karo", nil, .faster(1)), ("dheere karo", nil, .faster(-1)), ("hurry up", nil, nil), ("jaldi karo", nil, nil), ("aaram se", nil, nil), ("go fast", nil, nil), ("you’re too fast", nil, nil), ("calm mode", nil, nil),
        ] as [(String, Setting?, Setting?)] {
            #expect(Setting.read(text, called: false) == talking && Setting.passing(text) == working, "\(text)")
        }
    }

    @Test(arguments: [
        "make the video faster", "play it faster", "speak faster", "talk slower", "speak slowly", "faster than a train", "is it faster", "work faster?", "slow down the video", "slow down the music a bit", "which one is faster", "my Mac is slow", "make my Mac faster", "speed", "normal",
        "what is the normal speed of light", "a normal speed limit", "why are you so slow", "don’t slow down", "don’t work faster", "work", "fast food near me", "fastest route home", "open Fast", "play at normal speed", "video tez karo", "awaaz tez karo", "gaana dheere karo",
        "pankha tez karo", "jaldi se mail bhejo", "write work faster", "calm", "calm music", "play some calm music", "search for work faster", "set the speed of the video to fast", "too fast", "pay faster", "send it faster", "yes faster", "no slower", "stop",
    ]) func onlyTalkingAboutSpeedChangesNothing(_ text: String) {
        #expect(Setting.read(text) == nil && Setting.read(text, called: false) == nil && Setting.passing(text) == nil, "\(Talk.shown(text, to: "a"))")
    }

    /// "It" is Fastdive only while that works. Otherwise it is a film, or whatever else goes on.
    @Test func speedItUpIsAboutWhatGoesOn() {
        #expect(Setting.read("speed it up") == nil && Setting.passing("speed it up") == .faster(1))
        #expect(Setting.read("slow it down a bit") == nil && Setting.passing("slow it down a bit") == .faster(-1))
    }

    @Test func thePaceBySayingSo() async {
        #expect(dive.pace == .balanced)
        for (text, pace, words) in [
            ("work faster", .fast, "Okay, I’m quicker now."), ("faster", .fast, "That’s as fast as I go."), ("normal speed", .balanced, "Okay, back to my normal speed."), ("slow down so I can follow", .calm, "Okay, I’ll rest after each step now."),
            ("slower", .calm, "That’s as slow as I go."), ("work faster", .balanced, "Okay, back to my normal speed."), ("तेज़ करो", .fast, "ठीक है, अब काम तेज़ चलेगा।"),
        ] as [(String, Pace, String)] {
            hear("Fastdive, " + text)
            #expect(await soon { dive.words == words }, "\(text): \(dive.words)")
            #expect(dive.pace == pace && UserDefaults.standard.string(forKey: "pace") == pace.rawValue)
        }
        #expect(mac.requests.isEmpty && mac.steps.isEmpty)
    }

    /// Its name would end the step under way. Without it, the work just gets faster.
    @Test func fasterWhileItWorks() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        try? await Task.sleep(for: .milliseconds(20))
        mac.calls("act", #"{"steps":[{"do":"click","id":1},{"do":"type","text":"milk"}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
        dive.voice.began = Date() + 2
        dive.voice.onWords?("faster")
        dive.voice.onEnd?("faster")
        #expect(dive.pace == .fast && dive.phase == .working)
        // In a call or in focus mode it can be for somebody else.
        mac.shared = true
        dive.voice.onEnd?("slow down")
        mac.shared = false
        dive.formal = true
        dive.voice.onEnd?("slow down")
        dive.formal = false
        dive.voice.onEnd?("hurry up")
        dive.voice.onEnd?("slow down the music")
        #expect(dive.pace == .fast)
        mac.slow = false
        mac.go()
        #expect(await soon { mac.steps.count == 2 })
        #expect(mac.requests.count == 1 && dive.phase == .working)
    }

    /// With its name it stops to listen, and then it goes on with the same request.
    @Test func fasterByNameKeepsTheWork() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1},{"do":"type","text":"milk"}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
        hear("Fastdive, work faster")
        #expect(await soon { dive.words == "Okay, I’m quicker now." } && dive.pace == .fast)
        mac.slow = false
        mac.go()
        #expect(await soon(8) { mac.requests.count == 2 && dive.phase == .working }, "\(mac.requests)")
        #expect(mac.requests.last?.contains("write a list") == true || mac.requests.last?.lowercased().contains("go on") == true, "\(mac.requests.last ?? "")")
    }

    @Test func aQuestionTakesNoPace() async {
        for text in ["faster", "work faster", "slow down", "normal speed", "speed up", "tez karo"] { for grave in [true, false] { #expect(Talk.answer(text, grave: grave) == .other) } }
        hear("Fastdive, order it")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":2}]}"#)
        #expect(await soon { dive.question?.grave == true })
        hear("faster")
        #expect(dive.question != nil && dive.pace == .balanced && mac.steps.isEmpty)
    }

    /// The person can see what each step did before the next one comes.
    @Test func calmRestsAfterEachStep() async {
        dive.pace = .calm
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        let start = Date()
        mac.calls("act", #"{"steps":[{"do":"scroll","amount":3},{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps.count == 1 } && Date().timeIntervalSince(start) < 0.4)
        #expect(await soon { mac.steps.count == 2 } && Date().timeIntervalSince(start) > 0.69)
        // A stop ends the rest, and nothing comes after it.
        dive.stop()
        try? await Task.sleep(for: .milliseconds(900))
        #expect(mac.steps.count == 2 && dive.words != "")
    }

    @Test func aCallerChangesNoPace() async {
        let far = Far()
        #expect(dive.take("work faster", from: far) == nil)
        #expect(await soon { mac.requests.count == 1 })
        dive.voice.onEnd?("slow down")
        #expect(dive.pace == .balanced)
    }

    // MARK: The voice

    @Test func aFemaleVoiceBySayingSo() async {
        #expect(speaks.voice == "M1" && speaks.side == .male)
        hear("Fastdive, use a female voice")
        #expect(await soon { dive.words == "Okay, this is my voice now." })
        #expect(speaks.side == .female && Tongue.natural.voice == "F2")
        hear("Fastdive, another voice")
        #expect(await soon { Tongue.natural.voice == "F4" })
        // Each side has the voice from before.
        hear("Fastdive, use a male voice")
        #expect(await soon { Tongue.natural.voice == "M1" })
        hear("Fastdive, महिला की आवाज़ में बोलो")
        #expect(await soon { Tongue.natural.voice == "F4" && dive.words.contains("मेरी आवाज़") })
        hear("Fastdive, use a female voice")
        #expect(await soon { dive.words.hasPrefix("This is one already") })
        #expect(Tongue.natural.voice == "F4" && mac.requests.isEmpty && mac.steps.isEmpty && panel.shown.isEmpty)
    }

    @Test func talkAboutVoicesGoesToTheModel() async {
        hear("Fastdive, the female voice in this song is great")
        #expect(await soon { mac.requests.count == 1 })
        #expect(speaks.voice == "M1")
    }

    @Test func aCompanyThatDoesNotSayItLetsThePersonListen() async {
        Tongue.chosen = .openai
        let speaks = Speaks.trial(key: true)
        dive.takers = []
        let spoken = SpokenSettings(dive, speaks: speaks) { [panel] in panel.shown.append($0) }
        hear("Fastdive, use a female voice")
        #expect(await soon { dive.words.hasPrefix("OpenAI doesn’t say") })
        #expect(panel.shown == [.voice] && Tongue.openai.voice == "marin" && !speaks.hasSides)
        _ = spoken
    }

    @Test func theWorkGoesOnAfterIt() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
        hear("use a female voice")
        #expect(speaks.side == .male && dive.phase == .working)
        hear("Fastdive, use a female voice")
        #expect(await soon { speaks.side == .female && dive.words.hasPrefix("Okay") })
        mac.go()
        #expect(await soon(6) { dive.phase == .working && dive.mood == .thinking })
    }

    /// None of these is a yes, and the payment is still not made after them.
    @Test(arguments: ["use a female voice", "another voice", "open the control panel", "think with Codex", "think with Mistral", "switch to Claude Code"]) func aQuestionIsNotAnswered(_ text: String) async {
        for grave in [true, false] { #expect(Talk.answer(text, grave: grave) == .other) }
        hear("Fastdive, order it")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":2,"risky":true,"about":"pays 499 rupees to Amazon"}]}"#)
        #expect(await soon { dive.question?.grave == true })
        hear(text)
        #expect(dive.question != nil && speaks.voice == "M1" && dive.brain == .code && panel.shown.isEmpty)
        hear("Fastdive, " + text)
        #expect(await soon { speaks.voice != "M1" || dive.brain != .code || !panel.shown.isEmpty || dive.words.hasSuffix("already.") })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(mac.steps.isEmpty)
    }

    // MARK: The control panel

    @Test func thePanelOpens() async {
        hear("Fastdive, open settings")
        #expect(await soon { panel.shown == [nil] })
        hear("open the control panel")
        #expect(await soon { panel.shown == [nil, nil] })
        // This is about the Mac.
        hear("open settings")
        #expect(panel.shown.count == 2)
    }

    // MARK: What it thinks with

    @Test func whatItThinksWithSaysWhereWordsGo() async {
        #expect(dive.brain == .code)
        hear("Fastdive, think with Codex")
        #expect(await soon { dive.brain == .codex })
        #expect(await soon { dive.words.hasPrefix("I think with Codex now. ") && dive.words.contains("go to OpenAI") })
        #expect(dive.phase == .idle && mac.requests.isEmpty && UserDefaults.standard.string(forKey: "brain") == "codex")
        // The next request goes on from there.
        #expect(await soon { dive.link == .ready || dive.link == .starting })
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.ends("Done.")
        #expect(await soon { dive.words == "Done." })
        hear("Fastdive, use Codex")
        #expect(await soon { dive.words == "I think with Codex already." })
    }

    @Test func eachCompanyIsNamedInOneSentence() async {
        for (text, brain, company) in [("use OpenAI", .openai, "OpenAI"), ("think with Claude", .code, "Anthropic")] as [(String, Brain, String)] {
            hear("Fastdive, " + text)
            #expect(await soon { dive.brain == brain && dive.words.contains(" go to \(company)") }, "\(dive.words)")
            #expect(dive.words.count < 170 && !dive.words.contains("New,"))
        }
    }

    @Test func withoutAKeyThePanelOpens() async {
        hear("Fastdive, use Mistral")
        #expect(await soon { dive.words.contains("needs a key first") })
        #expect(dive.brain == .code && panel.shown == [.brain])
        hear("Fastdive, think with my own model")
        #expect(await soon { dive.words.hasPrefix("I don’t know your own address") })
        #expect(dive.brain == .code && panel.shown == [.brain, .brain])
    }

    @Test func onlyThePersonAtTheMacCanChangeIt() async {
        let far = Far()
        #expect(dive.take("think with Codex", from: far) == nil)
        #expect(await soon { mac.requests.count == 1 })
        #expect(dive.brain == .code && panel.shown.isEmpty)
        mac.ends("I can’t do that.")
        #expect(await soon { far.said.contains("I can’t do that.") })
        #expect(await soon(5) { dive.phase == .idle })
        // Without its name, it can be for somebody else.
        hear("switch to Claude Code")
        hear("use OpenAI")
        #expect(dive.brain == .code)
        // A page that plays a voice.
        mac.shared = true
        hear("Fastdive, think with Codex")
        #expect(await soon { panel.shown == [.brain] })
        #expect(dive.brain == .code && dive.words.hasPrefix("Others can be heard"))
    }

    @Test func escapeBeforeItIsFoundChangesNothing() async {
        dive.takers = []
        let slow = SpokenSettings(dive, speaks: speaks, state: { _ in
            try? await Task.sleep(for: .milliseconds(200))
            return .ready
        }) { _ in }
        hear("Fastdive, think with Codex")
        #expect(dive.phase == .working)
        dive.stop()
        #expect(dive.words == "Stopped.")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(dive.brain == .code)
        _ = slow
    }

    // MARK: By hand

    @Test func eachSideKeepsItsVoice() {
        speaks.picked = "M3"
        #expect(speaks.take(.female) && speaks.voice == "F2")
        speaks.picked = "F5"
        #expect(speaks.take(.male) && speaks.voice == "M3" && speaks.take(.female) && speaks.voice == "F5")
        #expect(speaks.voices(.female).map(\.id) == ["F2", "F4", "F3", "F5", "F1"] && speaks.voices(.male).count == 5 && speaks.voices(nil).isEmpty)
        for _ in 0..<5 { speaks.next() }
        #expect(speaks.voice == "F5")
    }

    @Test func anotherCompanySpeaksWithTheSameKindOfVoice() {
        speaks.take(.female)
        speaks.take(.male)
        speaks.speak(with: .google)
        #expect(Tongue.chosen == .google && speaks.voice == "Achird")
        // What the person picked there counts.
        speaks.picked = "Kore"
        speaks.speak(with: .natural)
        speaks.speak(with: .google)
        #expect(speaks.voice == "Kore" && speaks.side == .female)
    }

    @Test func aVoiceOfTheirOwnIsOnItsSide() async {
        Tongue.chosen = .elevenlabs
        Tongue.labels = ["mine": "female", "robot": "neutral"]
        let speaks = Speaks.trial(key: true, saved: [("mine", "Grandma"), ("robot", "Robot"), ("old", "Before")])
        #expect(await soon { speaks.voices.count == 11 })
        #expect(speaks.voices(.female).map(\.name).last == "Grandma" && speaks.voices(nil).map(\.name) == ["Robot", "Before"])
        speaks.picked = "mine"
        speaks.take(.male)
        #expect(speaks.voice == "gOupLcAkjEnguROwi4oS" && speaks.take(.female) && speaks.voice == "mine")
        speaks.picked = "robot"
        #expect(speaks.side == nil && speaks.hasSides)
        speaks.next()
        #expect(speaks.voice == "old")
    }
}

/// Pictures of the voice section and of the choice in the setup window, for eyes. No window shows.
///
///   FASTDIVE_VOICES=<folder> swift test --filter VoicePictures
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["FASTDIVE_VOICES"] != nil))
struct VoicePictures {
    private let before = Before()

    @Test(arguments: Tongue.allCases, [Gender.female, .male]) func draws(_ tongue: Tongue, _ side: Gender) async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["FASTDIVE_VOICES"]!), dive = Dive(trial: Trial())
        Tongue.chosen = tongue
        // The female ones are pictures with a key, and with voices of the person's own.
        let speaks = Speaks.trial(key: side == .female, saved: tongue == .elevenlabs ? [("a", "Grandma"), ("b", "Robot")] : [])
        speaks.take(side)
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            let name = "\(tongue)-\(side)-\(look == .aqua ? "light" : "dark").png"
            let pane = ScrollView { VStack(alignment: .leading, spacing: 20) { VoicePane(dive: dive, speaks: speaks) }.padding(24).frame(maxWidth: .infinity, alignment: .leading) }
            try await draw(pane.frame(width: 580, height: 660), look, folder.appending(path: "pane-" + name))
            try await draw(VoicesView(speaks: speaks), look, folder.appending(path: "popover-" + name))
        }
    }

    private func draw(_ view: some View, _ look: NSAppearance.Name, _ file: URL) async throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])!.write(to: file)
    }
}
