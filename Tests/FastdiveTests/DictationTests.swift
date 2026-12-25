@testable import Fastdive
@testable import FastdiveKit
import Foundation
import Testing

/// A field to write in. Nothing on the Mac is read or written.
private final class Sheet: Desk, @unchecked Sendable {
    var spot = Spot()
    var text = ""
    /// The app says what stands before the cursor.
    var tells = true
    private(set) var writes: [String] = []
    private(set) var halts = 0

    init() {
        (spot.app, spot.bundle, spot.role, spot.name) = ("Notes", "com.apple.Notes", "AXTextArea", "Body")
        (spot.writable, spot.lines, spot.field, spot.caret) = (true, true, 1, CGRect(x: 10, y: 10, width: 1, height: 16))
    }

    func look() async -> Spot {
        var now = spot
        now.before = tells ? String(text.suffix(60)) : nil
        return now
    }

    func write(_ new: String, in at: Spot) async -> Bool {
        guard at.field == spot.field else { return false }
        writes.append(new)
        text += new
        return true
    }

    func erase(_ old: String, in at: Spot, sure: Bool) async -> Bool {
        guard at.field == spot.field, tells ? text.hasSuffix(old) : sure else { return false }
        text.removeLast(old.count)
        return true
    }

    func names() async -> [String] { [] }
    func halt() { halts += 1 }
}

@MainActor
@Suite(.serialized)
struct DictationTests {
    private let mac = Trial()
    private let sheet = Sheet()
    private let dive: Dive
    private let dictation: Dictation

    init() {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        dive.connect()
        dictation = Dictation(dive, desk: sheet)
        // Sentences end only when a test wants it.
        dictation.breath = 60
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

    /// Says these pieces one after the other, and waits for the text.
    private func dictate(_ pieces: String..., gives text: String, line: Int = #line) async {
        for piece in pieces { hear(piece) }
        let ok = await soon { sheet.text == text }
        #expect(ok, "line \(line): \(sheet.text)")
    }

    private func start(_ words: String = "Fastdive, take dictation") {
        hear(words)
        #expect(dictation.on)
    }

    @Test(arguments: ["Fastdive, take dictation", "start dictation", "Write what I say.", "dictation shuru karo"])
    func itStarts(_ words: String) async {
        start(words)
        #expect(dive.phase == .working && dive.mood == .working && dive.acting)
        await dictate("Hello there.", gives: "Hello there")
        // No model has heard of any of it.
        #expect(mac.requests.isEmpty && mac.steps.isEmpty)
    }

    @Test func piecesBecomeText() async {
        start()
        await dictate("Dear Paul, new line, thank you for the quotes.", "I will look at them.", "And then I call you.", "New paragraph.", "Is Friday okay?", gives: "Dear Paul,\nThank you for the quotes. I will look at them and then I call you.\n\nIs Friday okay?")
        #expect(dictation.on)
    }

    @Test func aSentenceEndsAfterAMoment() async {
        dictation.breath = 0.2
        start()
        await dictate("Hello there.", gives: "Hello there")
        #expect(await soon { sheet.text == "Hello there." })
        await dictate("And more.", gives: "Hello there. And more")
        #expect(await soon { sheet.text == "Hello there. And more." })
        // That was no end, only a breath.
        await dictate("I would like to.", gives: "Hello there. And more. I would like to")
        try? await Task.sleep(for: .milliseconds(600))
        await dictate("The big one.", gives: "Hello there. And more. I would like to the big one")
    }

    @Test func itGoesOnAfterWhatStandsThere() async {
        sheet.text = "We need milk and"
        start()
        await dictate("The bread.", gives: "We need milk and the bread")
    }

    @Test func uncertainWordsShowAndGo() async {
        start()
        #expect(dive.words.hasPrefix("I’m writing") && dive.hinting)
        dive.voice.onWords?("hello")
        #expect(dive.words == "hello" && dive.hinting && sheet.text.isEmpty)
        dive.voice.onEnd?("Hello.")
        #expect(await soon { sheet.text == "Hello" && dive.words.isEmpty })
        #expect(await soon { dive.caret == sheet.spot.caret })
    }

    @Test func scratchThatTakesBackThePiece() async {
        start()
        await dictate("One is here.", "Two is there.", gives: "One is here. Two is there")
        await dictate("Scratch that.", gives: "One is here")
        await dictate("Three is new.", gives: "One is here. Three is new")
        // Somebody typed something.
        sheet.text += "x"
        hear("scratch that")
        #expect(await soon { dive.words.hasPrefix("I can’t") })
        #expect(sheet.text == "One is here. Three is newx")
    }

    @Test func thereIsNothingToTakeBack() async {
        sheet.text = "Mine."
        start()
        hear("scratch that")
        #expect(await soon { dive.words.hasPrefix("There’s nothing") })
        #expect(sheet.text == "Mine.")
    }

    @Test(arguments: ["Stop dictation.", "Fastdive, stop.", "dictation band karo"])
    func itStops(_ words: String) async {
        start()
        await dictate("See you soon.", words, gives: "See you soon.")
        #expect(await soon { !dictation.on && dive.scribe == nil })
        // What is said now is for nobody.
        hear("yes that was good")
        hear("see you tomorrow")
        #expect(sheet.text == "See you soon." && mac.requests.isEmpty)
        #expect(await soon { dive.phase == .idle })
    }

    @Test func escapeStopsAtOnce() async {
        start()
        await dictate("Hello.", gives: "Hello")
        dive.voice.onWords?("and please send")
        // This is what Escape does.
        dive.stop()
        #expect(!dictation.on && dive.phase == .idle && sheet.halts > 0 && dive.caret == nil)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(sheet.text == "Hello" && mac.requests.isEmpty)
    }

    @Test(arguments: ["Send it.", "Click Send.", "yes, go ahead", "stop", "Press return.", "delete everything", "Open Safari.", "focus mode"])
    func wordsAreOnlyText(_ words: String) async {
        start()
        hear(words)
        #expect(await soon { !sheet.text.isEmpty })
        #expect(dictation.on && mac.steps.isEmpty && mac.requests.isEmpty && !dive.formal)
        #expect(sheet.text.lowercased() == words.lowercased().trimmingCharacters(in: ["."]))
    }

    @Test func withTheNameItIsARequestAndThenItGoesOn() async {
        start()
        await dictate("See you soon.", "Fastdive, send it.", gives: "See you soon.")
        #expect(await soon { mac.requests.count == 1 })
        #expect(mac.requests[0].hasSuffix("Request: send it.") && !dictation.on)
        mac.calls("act", #"{"steps":[{"do":"click","id":2,"risky":true,"about":"sends the mail to Paul"}]}"#)
        #expect(await soon { dive.question != nil })
        // Nothing of the text went along, and nothing goes on without a yes.
        #expect(!mac.requests[0].contains("See you") && mac.steps.isEmpty)
        hear("yes")
        #expect(await soon { mac.steps.count == 1 })
        #expect(sheet.text == "See you soon.")
        mac.ends("Sent.")
        #expect(await soon { dictation.on })
        await dictate("The next one.", gives: "See you soon. The next one")
    }

    @Test func itDoesNotGoOnSomewhereElse() async {
        start()
        await dictate("See you soon.", "Fastdive, close it.", gives: "See you soon.")
        #expect(await soon { mac.requests.count == 1 })
        sheet.spot.field = 2
        mac.ends("Closed.")
        #expect(await soon(5) { dive.phase == .idle })
        #expect(!dictation.on)
        hear("so what do you think")
        #expect(sheet.text == "See you soon.")
    }

    @Test func itDoesNotGoOnAfterAStop() async {
        start()
        await dictate("See you soon.", "Fastdive, look it up.", gives: "See you soon.")
        #expect(await soon { mac.requests.count == 1 })
        hear("Fastdive, stop")
        #expect(await soon(5) { dive.phase == .idle })
        #expect(!dictation.on)
    }

    @Test(arguments: ["password", "locked", "private", "terminal", "built in", "question"])
    func itStaysOut(_ place: String) async {
        start()
        await dictate("Hello.", gives: "Hello")
        switch place {
        case "password": sheet.spot.sub = "AXSecureTextField"
        case "locked": sheet.spot.locked = true
        case "private": sheet.spot.bundle = "com.1password.1password"
        case "terminal": sheet.spot.bundle = "com.apple.Terminal"
        case "built in": sheet.spot.name = "Terminal 1, zsh"
        default: sheet.spot.bundle = "com.apple.UserNotificationCenter"
        }
        // The words come before it has looked again by itself.
        hear("open sesame new line")
        #expect(await soon { !dictation.on })
        #expect(sheet.text == "Hello" && dive.mood == .sorry && dive.words.contains("stopped"))
    }

    @Test func itNoticesByItself() async {
        start()
        sheet.spot.sub = "AXSecureTextField"
        #expect(await soon { !dictation.on })
        #expect(sheet.writes.isEmpty)
    }

    @Test func itFollowsToAnotherField() async {
        start()
        await dictate("Hello.", gives: "Hello")
        (sheet.spot.field, sheet.text) = (2, "")
        await dictate("Subject one.", gives: "Subject one")
        #expect(dictation.on)
        // The piece in the first field stays.
        (sheet.spot.field, sheet.text) = (1, "Hello")
        hear("scratch that")
        #expect(await soon { dive.words.hasPrefix("There’s nothing") } && sheet.text == "Hello")
    }

    @Test func lettersNeverGoWhereTheyAreShortcuts() async {
        sheet.spot.writable = false
        start()
        #expect(await soon { dive.words == "Click where I should write" })
        hear("delete this one")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(sheet.writes.isEmpty && dictation.on)
    }

    @Test func oneLineStaysOneLine() async {
        sheet.spot.lines = false
        start()
        await dictate("Quotes for March, new line, and April.", gives: "Quotes for March, and April")
        hear("stop dictation")
        #expect(await soon { !dictation.on })
        // A subject has no full stop.
        #expect(sheet.text == "Quotes for March, and April")
    }

    @Test func aCallEndsIt() async {
        start()
        await dictate("Hello.", gives: "Hello")
        mac.call = true
        hear("hi Paul how are you")
        #expect(await soon { !dictation.on })
        #expect(sheet.text == "Hello")
    }

    @Test func inACallAndWithAFilmItTakesTheName() async {
        (mac.call, mac.shared, dive.formal) = (true, true, true)
        hear("take dictation")
        #expect(!dictation.on)
        start("Fastdive, take dictation")
        await dictate("Hello there.", gives: "Hello there")
        #expect(dictation.on)
    }

    @Test func aLongSilenceEndsIt() async {
        dictation.patience = 0.3
        start()
        #expect(await soon { !dictation.on })
        #expect(dive.mood == .calm)
    }

    @Test func questionsOfOthersWait() async {
        start()
        async let answer = dive.ask(.init(title: "Push to main?"))
        await dictate("Yes.", gives: "Yes")
        #expect(dive.question == nil && dive.open == 1)
        hear("stop dictation")
        #expect(await soon(5) { dive.question != nil })
        hear("no")
        #expect(await answer == false)
    }

    @Test func workGoesOnAfterIt() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        start()
        await dictate("Hello.", gives: "Hello")
        #expect(mac.requests.count == 1)
        hear("stop dictation")
        #expect(await soon(5) { mac.requests.count == 2 })
        #expect(mac.requests[1].hasSuffix("Request: write a list"))
    }

    @Test func theMenuStartsItToo() async {
        dive.obey("take dictation")
        #expect(dictation.on)
        await dictate("Hello.", gives: "Hello")
        #expect(mac.requests.isEmpty)
    }

    @Test func aDeafAppIsWrittenFromMemory() async {
        sheet.tells = false
        start()
        await dictate("One is here.", "Two is there.", gives: "One is here. Two is there")
        await dictate("scratch that", gives: "One is here")
    }
}

/// The recognizer hears rare words better when it knows them.
@Test func namesAreFoundInTheWindow() {
    #expect(Pen.names(in: ["Send Anish the SignedBooks quotes", "for macOS 27, by Anish", "a b2b B2B OK"]) == ["Send", "Anish", "SignedBooks", "macOS", "B2B"])
}
