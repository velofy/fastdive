@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// Whole conversations with a Mac that is only played. See `Trial`.
@MainActor
@Suite(.serialized)
struct DiveTests {
    private let mac = Trial()
    private let dive: Dive

    init() {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        dive.connect()
    }

    private func soon(_ seconds: Double = 2, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Somebody says this, a few words at a time as the recognizer writes it, and is quiet.
    private func hear(_ text: String) {
        dive.voice.began = Date()
        let words = text.split(separator: " ")
        for i in words.indices { dive.voice.onWords?(words[...i].joined(separator: " ")) }
        dive.voice.onEnd?(text)
    }

    /// A job with a step that is still running.
    private func work() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
    }

    /// A question about a payment.
    private func order() async {
        hear("Fastdive, order it")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":2,"risky":true,"about":"pays 499 rupees to Amazon"}]}"#)
        #expect(await soon { dive.question != nil })
    }

    @Test(arguments: ["so are we going for lunch", "no I told him yesterday", "wait what did she say", "actually that is a good idea", "stop by the shop on your way", "open the door please", "hmm", "yes I know", "can you send me that later"])
    func talkDoesNotStopTheWork(_ text: String) async {
        await work()
        hear(text)
        #expect(dive.phase == .working && dive.words == "Click New Note")
        mac.go()
        #expect(await soon { mac.sent.last?["type"] as? String == "control_response" })
    }

    @Test(arguments: ["Stop.", "ruko", "Fastdive, stop"])
    func stopStops(_ text: String) async {
        await work()
        hear(text)
        #expect(dive.words == "Stopped.")
    }

    @Test func inFocusModeStopNeedsTheName() async {
        dive.formal = true
        await work()
        hear("stop")
        #expect(dive.phase == .working)
        hear("Fastdive stop")
        #expect(dive.words == "Stopped.")
    }

    /// Another model was picked in the middle of a job. The job ends, and the next request goes to a
    /// new session, which begins without the old talk.
    @Test func anotherModelCountsFromTheNextRequest() async {
        func sessions() -> Int { mac.sent.filter { ($0["request"] as? [String: Any])?["subtype"] as? String == "initialize" }.count }
        await work()
        #expect(sessions() == 1)
        dive.reconnect()
        #expect(await soon { sessions() == 2 } && dive.words == "Stopped.")
        mac.go()
        hear("Fastdive, what is on my screen")
        #expect(await soon { mac.requests.count == 2 })
        #expect(!mac.requests[1].contains("write a list"))
        mac.ends("Your notes.")
        #expect(await soon { dive.words == "Your notes." })
    }

    @Test func theNameGetsThroughAndTheWorkIsKept() async {
        await work()
        hear("Fastdive, add bread to it")
        #expect(await soon { mac.requests.count == 2 })
        #expect(mac.requests[1].contains(#"still working on "write a list""#) && mac.requests[1].hasSuffix("Request: add bread to it"))
    }

    @Test func onlyTheNameChangesNothing() async {
        await work()
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive")
        #expect(dive.phase == .listening)
        dive.voice.onEnd?("Fastdive")
        // Nobody says more.
        dive.stop()
        #expect(dive.phase != .listening || dive.hinting)
    }

    @Test func focusModeBySayingSo() async {
        await work()
        hear("focus mode")
        #expect(dive.formal && dive.phase == .working)
        hear("focus mode off")
        #expect(dive.formal)
        hear("Fastdive, focus mode off")
        #expect(!dive.formal)
    }

    @Test func inFocusModeOnlyTheNameCounts() async {
        dive.formal = true
        hear("open Safari and go to the news")
        #expect(dive.phase == .idle && mac.requests.isEmpty && mac.steps.isEmpty)
        hear("Fastdive, open Safari")
        #expect(await soon { mac.steps == ["Open Safari"] })
    }

    /// The recognizer changes its mind about the first words, so they opened the ear by mistake.
    @Test func aSentenceThatTurnsOutToBeTalkIsLeft() async {
        dive.voice.began = Date()
        dive.voice.onWords?("open is a")
        #expect(dive.phase == .listening)
        dive.voice.onPause?("Apple is a big")
        dive.voice.onEnd?("Apple is a big")
        #expect(dive.phase == .idle && dive.words.isEmpty)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(mac.requests.isEmpty)
    }

    /// Claude finds that the words are not for it. Nothing shows, and the ear is closed to what follows.
    @Test func roomTalkEndsWithoutAWord() async {
        hear("open the door for Ravi")
        #expect(await soon { mac.requests.count == 1 })
        #expect(mac.requests[0].contains("They did not say your name"))
        mac.ends("aside")
        #expect(await soon { dive.phase == .idle })
        #expect(dive.words.isEmpty)
        hear("he said it was too late for that")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(dive.phase == .idle && mac.requests.count == 1)
    }

    /// Somebody asks and gets an answer, and may go on without the name.
    private func answered() async {
        hear("Fastdive, what is seven times six")
        #expect(await soon { mac.requests.count == 1 })
        mac.ends("Forty-two.")
        #expect(await soon { dive.words == "Forty-two." && dive.isDone })
    }

    /// Words for somebody else, which Claude finds out. It is request `i`.
    private func stray(_ i: Int) async {
        hear("he came home late yesterday")
        #expect(await soon { mac.requests.count == i })
        mac.ends("aside")
        #expect(await soon { dive.phase == .idle })
    }

    @Test func oneWordToAFriendDoesNotEndTheTalk() async {
        await answered()
        await stray(2)
        hear("aur aath guna saat kitna hota hai")
        #expect(await soon { mac.requests.count == 3 })
        #expect(mac.requests.last?.hasSuffix("Request: aur aath guna saat kitna hota hai") == true)
    }

    /// Two in a row are a talk between others. Then it needs its name again, and says so once.
    @Test func afterTheTalkItSaysThatItNeedsItsName() async {
        await answered()
        for i in 2...3 { await stray(i) }
        hear("aur aath guna saat kitna hota hai")
        #expect(dive.phase == .idle && dive.words == "If that was for me, say “Fastdive” first")
        #expect(await soon(5) { dive.words.isEmpty })
        hear("he came home late yesterday")
        #expect(dive.words.isEmpty && mac.requests.count == 3)
        hear("bhai YouTube khol ke dekh")
        #expect(await soon { mac.requests.count == 4 })
    }

    /// It may be a film.
    @Test func itTellsNobodyWhileOthersCanBeHeard() async {
        await answered()
        for i in 2...3 { await stray(i) }
        mac.shared = true
        hear("aur aath guna saat kitna hota hai")
        #expect(dive.phase == .idle && dive.words.isEmpty)
    }

    @Test func withItsNameNothingIsRoomTalk() async {
        hear("Fastdive, open the door for Ravi")
        #expect(await soon { mac.requests.count == 1 })
        #expect(!mac.requests[0].contains("They did not say your name"))
    }

    @Test func aSpokenYesPays() async {
        await order()
        #expect(dive.question?.title == "Pay or order?" && dive.question?.detail == "Place Order" && dive.question?.about == "pays 499 rupees to Amazon")
        hear("Yes, go ahead.")
        #expect(await soon { mac.steps == ["Click Place Order"] })
        #expect(dive.question == nil)
    }

    @Test(arguments: ["okay", "yes that was a good film", "right", "what does it cost", "yes no", "hmm"])
    func otherWordsDoNotPay(_ text: String) async {
        await order()
        hear(text)
        #expect(dive.question != nil && mac.steps.isEmpty)
    }

    @Test func aSpokenNoIsANo() async {
        await order()
        hear("No, don’t.")
        #expect(dive.question == nil && mac.steps.isEmpty)
    }

    @Test func aYesFromBeforeDoesNotPay() async {
        await order()
        dive.voice.began = Date() - 60
        dive.voice.onEnd?("yes")
        #expect(dive.question != nil && mac.steps.isEmpty)
    }

    @Test(arguments: [true, false])
    func withOthersAYesNeedsTheName(_ film: Bool) async {
        if film { mac.shared = true } else { dive.formal = true }
        await order()
        #expect(dive.question?.named == true)
        hear("yes")
        #expect(dive.question != nil && mac.steps.isEmpty)
        hear("Fastdive, yes")
        #expect(await soon { mac.steps == ["Click Place Order"] })
    }

    /// A double click, or a yes that comes late, is not for the question that took the place of the first.
    @Test func aYesDoesNotReachTheNextQuestion() async {
        let first = Task { await dive.ask(.init(title: "Push?")) }
        #expect(await soon { dive.question != nil })
        let second = Task { await dive.ask(.init(title: "Delete all?")) }
        #expect(await soon { dive.open == 2 })
        let old = dive.question!
        dive.click(true, on: old)
        #expect(await first.value == true)
        #expect(await soon { dive.question?.title == "Delete all?" })
        dive.click(true, on: old)
        dive.click(true, on: dive.question!)
        hear("yes")
        #expect(dive.question?.title == "Delete all?")
        try? await Task.sleep(for: .seconds(1))
        dive.click(true, on: dive.question!)
        #expect(await second.value == true)
    }

    @Test func aSpokenYesCanBeOff() async {
        dive.hearsYes = false
        await order()
        hear("yes")
        #expect(dive.question != nil && mac.steps.isEmpty)
        hear("no")
        #expect(dive.question == nil)
    }

    @Test func otherPartsAskInTurn() async {
        async let first = dive.ask(.init(title: "Push to main?", who: "Claude Code"))
        #expect(await soon { dive.question?.title == "Push to main?" })
        async let second = dive.ask(.init(title: "Delete the branch?"))
        #expect(await soon { dive.open == 2 })
        hear("yes")
        #expect(await first == true)
        #expect(await soon { dive.question?.title == "Delete the branch?" })
        hear("no")
        #expect(await second == false)
        #expect(dive.question == nil && dive.phase == .idle)
    }

    @Test func aQuestionOfAnotherPartWaitsForARequest() async {
        async let answer = dive.ask(.init(title: "Push to main?"))
        #expect(await soon { dive.question != nil })
        hear("Fastdive, what is on my screen")
        #expect(await soon { mac.requests.count == 1 })
        #expect(dive.question == nil && dive.open == 1)
        mac.ends("Notes.")
        #expect(await soon(6) { dive.question?.title == "Push to main?" })
        hear("yes")
        #expect(await answer == true)
    }

    /// It sees another display, and the next step still goes to the front window.
    @Test func itLooksAtAnotherDisplay() async throws {
        mac.screen.merge(["displays": 2, "display": 1]) { $1 }
        mac.other = ["display": 2, "windows": [["app": "Safari", "title": "Velofy"]]]
        hear("Fastdive, what is on my other monitor")
        #expect(await soon { mac.requests.count == 1 })
        let count = mac.sent.count
        mac.calls("look", #"{"screen":2}"#)
        #expect(await soon { mac.sent.count > count })
        let line = try #require(String(data: JSONSerialization.data(withJSONObject: mac.sent.last!), encoding: .utf8))
        #expect(line.contains("Display 2 of 2") && line.contains("Velofy") && line.contains(Data("other".utf8).base64EncodedString()))
        mac.calls("act", #"{"steps":[{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
    }

    /// Somebody calls it in the middle of work, and picks another brain in the menu then.
    @Test func anotherSessionEndsTheWorkOfTheOld() async {
        await work()
        hear("Fastdive")
        #expect(dive.phase == .listening)
        dive.reconnect()
        #expect(await soon { dive.link == .ready })
        #expect(dive.phase == .idle && mac.requests.count == 1)
        mac.go()
        hear("Fastdive, what is on my screen")
        #expect(await soon { mac.requests.count == 2 })
    }

    /// Its closing words stand there, and it is called and left again. The next request still works.
    @Test func leavingIsNeverTheEndOfIt() async {
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1}],"say":"Made a note."}"#)
        #expect(await soon { dive.words == "Made a note." })
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive")
        dive.voice.onEnd?("Fastdive")
        dive.watch.onEscape?()
        #expect(await soon(5) { dive.phase == .idle })
        hear("Fastdive, what is on my screen")
        #expect(await soon { mac.requests.count == 2 })
    }

    /// The same in the middle of the work, which goes on.
    @Test func leavingInTheMiddleOfWorkGoesOn() async {
        await work()
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive, undo that")
        dive.voice.onPause?("Fastdive, undo that")
        dive.watch.onEscape?()
        mac.slow = false
        #expect(await soon(5) { mac.requests.last?.contains("write a list") == true && mac.requests.count == 2 })
    }

    @Test func nobodyAnswers() async {
        #expect(await dive.ask(.init(title: "Push to main?", patience: 0.1)) == nil)
        #expect(dive.question == nil && dive.open == 0)
    }
}
