import AppKit
@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// Questions that reach the person by text, and answers that come from the Mac, the phone or nowhere.
/// A minute here is a sixth of a second.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
final class AwayTests {
    private let mac = Trial()
    private let dive: Dive
    private let stand: Stand
    private let phone: Phone
    private let away: Away
    private var touched = 1000.0
    private let push = Dive.Ask(title: "Push to main?", detail: "git push origin main", about: "sends 3 commits to GitHub", who: "Claude Code", patience: 0.3)
    private let delete = Dive.Ask(title: "Delete the branch?", detail: "git branch -D old", who: "Codex", patience: 0.3)

    init() async throws {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        stand = try await Stand()
        phone = Phone(dive, trial: (stand.url, "+14155550132", 0.02))
        away = Away(dive, phone)
        (away.after, away.sleeps, away.rings, away.minute) = (1, false, false, 0.16)
        away.idle = { [weak self] in self?.touched ?? 0 }
        phone.locked = { false }
        phone.letters.margin = 0.02
        dive.connect()
        phone.start()
        #expect(await soon { phone.state == .on })
    }

    deinit {
        let phone = phone
        Task { @MainActor in phone.stop() }
    }

    private func soon(_ seconds: Double = 3, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// So many texts are on the phone, and the last of them for long enough to be read.
    private func out(_ n: Int) async {
        #expect(await soon { stand.texts.count == n && phone.letters.all.allSatisfy { $0.sent < Date() - 0.05 } })
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func hear(_ text: String) {
        dive.voice.began = Date()
        dive.voice.onEnd?(text)
    }

    /// The number that a text wants in its answer.
    private func number(_ text: String?) -> String {
        guard let text, let at = text.range(of: "Reply yes ") else { return "none" }
        let number = text[at.upperBound...].prefix { $0.isNumber }
        return number.isEmpty ? "none" : String(number)
    }

    /// A question about a payment that somebody at the Mac asked for.
    private func order() async {
        hear("Fastdive, order it")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":2,"risky":true,"about":"pays 499 rupees to Amazon"}]}"#)
        #expect(await soon { dive.question != nil })
    }

    // MARK: Going out

    @Test func aYesByTextCounts() async {
        async let answer = dive.ask(push)
        await out(1)
        #expect(stand[0] == "Claude Code asks: Push to main?\n\ngit push origin main\n\nsends 3 commits to GitHub\n\nReply yes or no.")
        #expect(dive.question?.title == "Push to main?")
        stand.text("Yes")
        #expect(await answer == true)
        #expect(dive.question == nil && dive.open == 0)
        #expect(await soon { stand.texts.last == "Okay, yes. I told Claude Code." })
        #expect(mac.requests.isEmpty)
    }

    @Test func aNoByTextCounts() async {
        async let answer = dive.ask(push)
        await out(1)
        stand.text("no, don’t")
        #expect(await answer == false)
        #expect(dive.question == nil)
    }

    @Test func whoIsAtTheMacGetsNoText() async {
        touched = 0
        #expect(await dive.ask(push) == nil)
        await wait(0.2)
        #expect(stand.texts.isEmpty)
    }

    @Test func aLockedMacIsAnEmptyOne() async {
        touched = 0
        phone.locked = { true }
        async let answer = dive.ask(push)
        await out(1)
        stand.text("yes")
        #expect(await answer == true)
    }

    @Test func atNightAndWithNeverNothingGoesOut() async {
        away.sleeps = true
        for hour in [22, 3, 7] {
            away.hour = { hour }
            #expect(await dive.ask(push) == nil)
        }
        (away.sleeps, away.after) = (false, 0)
        #expect(await dive.ask(push) == nil)
        #expect(stand.texts.isEmpty)
        (away.sleeps, away.after) = (true, 1)
        away.hour = { 8 }
        async let answer = dive.ask(push)
        #expect(await soon { stand.texts.count == 1 })
        dive.reply(false)
        #expect(await answer == false)
    }

    @Test func aFewInAnHour() async {
        for n in 1...5 {
            async let answer = dive.ask(push)
            #expect(await soon { stand.texts.count == n })
            dive.reply(false)
            #expect(await answer == false)
        }
        #expect(await dive.ask(push) == nil)
        #expect(stand.texts.count == 5)
    }

    @Test func withFiveMinutesTheQuestionWaitsThatLong() async {
        away.after = 5
        async let answer = dive.ask(push)
        await wait(0.5)
        #expect(dive.open == 1 && stand.texts.isEmpty)
        #expect(await soon { stand.texts.count == 1 })
        dive.reply(true)
        #expect(await answer == true)
    }

    @Test func theMenuIsThereWithALine() {
        let menu = NSMenu()
        away.add(to: menu)
        #expect(menu.items.map(\.title) == ["When I’m Away"])
        let items = menu.items[0].submenu?.items ?? []
        #expect(items.prefix(4).map(\.title) == ["Text Me After 1 Minute", "Text Me After 2 Minutes", "Text Me After 5 Minutes", "Never Text Me"])
        #expect(items.prefix(4).map(\.state) == [.on, .off, .off, .off])
        let none = NSMenu(), other = Dive(trial: Trial())
        Away(other, Phone(other)).add(to: none)
        #expect(none.items.isEmpty)
    }

    // MARK: No answer

    @Test func noAnswerIsNoYes() async {
        phone.letters.time = 0.3
        #expect(await dive.ask(push) == nil)
        #expect(stand.texts.count == 1 && dive.question == nil)
        stand.text("yes")
        #expect(await soon { stand.texts.count == 2 })
        #expect(stand[1] == "That came too late, so it didn’t count. “Push to main?” is over.")
        #expect(mac.requests.isEmpty)
    }

    @Test func whatDoesNotArriveIsNoYes() async {
        stand.status = 402
        async let answer = dive.ask(push)
        #expect(await soon { phone.trouble != nil })
        #expect(dive.question?.title == "Push to main?" && stand.texts.isEmpty)
        dive.reply(false)
        #expect(await answer == false)
    }

    @Test func otherNumbersCannotAnswer() async {
        async let answer = dive.ask(push)
        await out(1)
        stand.text("yes", from: "0199")
        await wait(0.2)
        #expect(dive.open == 1 && mac.requests.isEmpty)
        dive.reply(false)
        #expect(await answer == false)
    }

    /// The network was away, and the text came through after more than three minutes.
    @Test func anOldTextIsNoYes() async {
        async let answer = dive.ask(push)
        await out(1)
        phone.letters.all[0].sent -= 300
        stand.text("yes", ago: 200)
        #expect(await soon { stand.texts.count == 2 })
        #expect(stand[1].hasPrefix("Your answer reached me too late, so I didn’t count it.") && dive.open == 1)
        stand.text("yes \(number(stand[1]))")
        #expect(await answer == true)
    }

    // MARK: The Mac, the phone and the clock at once

    @Test func anAnswerAtTheMacEndsIt() async {
        async let first = dive.ask(push)
        #expect(await soon { stand.texts.count == 1 })
        hear("no")
        #expect(await first == false)
        async let second = dive.ask(delete)
        #expect(await soon { dive.question?.title == "Delete the branch?" })
        // The person had not heard of it, and still says yes to the first one.
        stand.text("yes")
        #expect(await soon { stand.texts.contains("“Push to main?” was already answered at your Mac, with no.") })
        #expect(dive.question?.title == "Delete the branch?")
        dive.reply(false)
        #expect(await second == false)
    }

    @Test func aLateYesDoesNotAnswerTheNextQuestion() async {
        async let first = dive.ask(push)
        #expect(await soon { stand.texts.count == 1 })
        hear("no")
        #expect(await first == false)
        async let second = dive.ask(delete)
        await out(2)
        // An answer to this one needs its number, because another is still on the phone.
        let number = number(stand[1])
        #expect(number != "none")
        stand.text("yes")
        #expect(await soon { stand.texts.count == 3 })
        #expect(dive.open == 1 && stand[2].contains("Codex: Delete the branch? Reply yes \(number) or no \(number)."))
        stand.text("Yes \(number)")
        #expect(await second == true)
    }

    @Test func theSameYesTwiceIsForOne() async {
        async let first = dive.ask(push)
        await out(1)
        stand.text("yes")
        #expect(await first == true)
        async let second = dive.ask(delete)
        #expect(await soon { dive.question != nil })
        stand.text("yes")
        await wait(0.15)
        #expect(dive.open == 1)
        #expect(await soon { stand.texts.contains { $0.hasPrefix("Codex asks") } })
        stand.text("ok")
        await wait(0.2)
        #expect(dive.open == 1 && mac.requests.isEmpty)
        dive.reply(false)
        #expect(await second == false)
    }

    @Test func eachAnswerIsForItsOwnQuestion() async {
        async let first = dive.ask(push)
        async let second = dive.ask(delete)
        await out(2)
        let one = stand.texts.first { $0.contains("Push to main?") }, two = stand.texts.first { $0.contains("Delete the branch?") }
        #expect(one != nil && two != nil)
        stand.text("yes")
        #expect(await soon { stand.texts.count == 3 })
        #expect(dive.open == 2 && stand[2].hasPrefix("2 questions wait for your answer."))
        let codex = phone.letters.all.first { $0.question.who == "Codex" }!.number, claude = phone.letters.all.first { $0.question.who == "Claude Code" }!.number
        stand.text("no \(codex)")
        #expect(await second == false)
        #expect(dive.open == 1)
        stand.text("yes \(claude)")
        #expect(await first == true)
    }

    /// It was on its way when the question came.
    @Test func aYesFromBeforeDoesNotCount() async {
        phone.letters.margin = 5
        async let answer = dive.ask(push)
        #expect(await soon { stand.texts.count == 1 })
        stand.text("yes")
        #expect(await soon { stand.texts.count == 2 })
        #expect(dive.open == 1)
        stand.text("yes \(number(stand[1]))")
        #expect(await answer == true)
    }

    /// The Mac answers while the text is on its way out.
    @Test func theMacIsQuickerThanTheText() async {
        stand.delay = 0.3
        async let answer = dive.ask(push)
        #expect(await soon { phone.letters.all.count == 1 })
        #expect(stand.texts.isEmpty)
        dive.reply(false)
        #expect(await answer == false)
        await out(1)
        stand.text("yes")
        #expect(await soon { stand.texts.last == "“Push to main?” was already answered at your Mac, with no." })
    }

    @Test func aChangeOfMindIsTold() async {
        async let answer = dive.ask(push)
        await out(1)
        stand.text("yes")
        #expect(await answer == true)
        stand.text("no")
        #expect(await soon { stand.texts.last == "“Push to main?” was already answered, with yes." })
    }

    /// Who asked gave up, for example because the agent was closed.
    @Test func whoAskedIsGone() async {
        let task = Task { await dive.ask(push) }
        await out(1)
        task.cancel()
        #expect(await task.value == nil)
        stand.text("yes")
        #expect(await soon { stand.texts.last?.hasPrefix("That came too late") == true })
    }

    // MARK: Its own steps

    @Test func itsOwnQuestionGoesOutAndSoDoesTheResult() async {
        await order()
        await out(1)
        #expect(stand[0] == "Fastdive on your Mac asks: Pay or order?\n\nPlace Order\n\nAs I read it: pays 499 rupees to Amazon\n\nReply yes or no.")
        stand.text("yes")
        #expect(await soon { mac.steps == ["Click Place Order"] })
        mac.ends("It's ordered.")
        #expect(await soon { stand.texts.last == "It's ordered." })
        #expect(dive.caller == nil)
    }

    @Test func aNoByTextStopsItsOwnStep() async {
        await order()
        await out(1)
        stand.text("no")
        #expect(await soon { dive.question == nil })
        await wait(0.1)
        #expect(mac.steps.isEmpty)
    }

    /// Nothing can be pressed there, so a yes would be worth nothing.
    @Test func aLockedMacCannotDoItsOwnStep() async {
        await order()
        phone.locked = { true }
        await wait(0.4)
        #expect(stand.texts.isEmpty && dive.question != nil)
        phone.locked = { false }
        await out(1)
        phone.locked = { true }
        stand.text("yes")
        #expect(await soon { stand.texts.count == 2 })
        #expect(stand[1].hasPrefix("Your Mac is locked") && mac.steps.isEmpty && dive.question != nil)
    }

    @Test func anOldOwnQuestionIsAskedAgain() async {
        await order()
        await out(1)
        phone.letters.all[0].sent -= 700
        stand.text("yes")
        #expect(await soon { stand.texts.count == 2 })
        #expect(mac.steps.isEmpty && stand[1].hasPrefix("That was a while ago, so I ask you again."))
        stand.text("yes \(number(stand[1]))")
        #expect(await soon { mac.steps == ["Click Place Order"] })
    }

    // MARK: Requests by text

    /// A question of an agent stands on the screen when a request comes by text, and that request has
    /// a question too.
    @Test func aRequestByTextDoesNotAnswerAnAgent() async {
        away.after = 0
        async let answer = dive.ask(.init(title: "Push to main?", who: "Claude Code", patience: 30))
        #expect(await soon { dive.question != nil })
        stand.text("order it")
        #expect(await soon { mac.requests.count == 1 })
        #expect(dive.question == nil)
        mac.calls("act", #"{"steps":[{"do":"click","id":2,"risky":true}]}"#)
        await out(1)
        #expect(stand[0].hasPrefix("Pay or order?"))
        stand.text("yes")
        #expect(await soon { mac.steps == ["Click Place Order"] })
        #expect(dive.open == 1)
        mac.ends("Done.")
        #expect(await soon(6) { dive.question?.title == "Push to main?" })
        dive.reply(false)
        #expect(await answer == false)
    }

    @Test func statusNeedsNoModel() async {
        away.after = 0
        dive.tools["agents"] = { _ in (true, "Claude Code works on the site.") }
        dive.tools["job"] = { _ in (false, "No.") }
        dive.tools["routine"] = { json in (true, String(decoding: json, as: UTF8.self) == #"{"do":"list"}"# ? "News at eight." : "?") }
        async let answer = dive.ask(.init(title: "Push to main?", detail: "git push", who: "Claude Code", patience: 30))
        #expect(await soon { dive.question != nil })
        stand.text("What are my agents doing?")
        await out(1)
        #expect(stand[0] == "I’m not doing anything right now.\n\nAgents: Claude Code works on the site.\n\nRoutines: News at eight.\n\nClaude Code asks: Push to main?\n\ngit push\n\nReply yes or no.")
        #expect(mac.requests.isEmpty)
        stand.text("yes")
        #expect(await answer == true)
    }

    @Test func statusWhileItWorks() async {
        mac.slow = true
        hear("Fastdive, write a list")
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps == ["Click New Note"] })
        stand.text("status")
        #expect(await soon { stand.texts == ["I’m working on “write a list”."] || stand.texts == ["I’m working on “write a list”. Right now: Click New Note."] })
        #expect(mac.requests.count == 1 && dive.phase == .working)
        mac.go()
    }

    @Test func whatItDid() async {
        phone.recent = { "I ordered the book." }
        stand.text("what did you do?")
        #expect(await soon { stand.texts == ["I ordered the book."] })
        #expect(mac.requests.isEmpty)
        phone.recent = nil
        stand.text("what did you do today")
        #expect(await soon { mac.requests.count == 1 })
    }

    // MARK: Calls

    /// Somebody on the phone.
    private final class Person: Listener {
        var open = true
        var heard: [String] = []
        func says(_ text: String) { heard.append(text) }
        func asks(_ question: String, _ detail: String, grave: Bool) { heard.append(question) }
        func ends(_ text: String) { heard.append(text) }
    }

    @Test func aSpokenYesInACallIsNotEnough() async {
        away.after = 0
        let person = Person()
        async let answer = dive.ask(.init(title: "Push to main?", who: "Claude Code", patience: 30))
        #expect(await soon { dive.question != nil })
        phone.ask("status", call: person)
        #expect(await soon { person.heard.count == 1 && stand.texts.count == 1 })
        #expect(person.heard[0].hasSuffix("Claude Code asks: Push to main? I’ve texted you. Reply yes there."))
        phone.ask("yes", call: person)
        #expect(dive.open == 1 && person.heard.last == "Reply yes to the text that I sent you.")
        await wait(0.1)
        stand.text("yes")
        #expect(await answer == true)
    }

    @Test func aSpokenYesInACallIsEnoughForLittleThings() async {
        away.after = 0
        let person = Person()
        async let answer = dive.ask(.init(title: "Go on?", grave: false, patience: 30))
        #expect(await soon { dive.question != nil })
        phone.ask("status", call: person)
        #expect(await soon { person.heard.count == 1 })
        #expect(person.heard[0].hasSuffix("Say yes or no.") && stand.texts.isEmpty)
        phone.ask("yes", call: person)
        #expect(await answer == true)
        // The question is over, and the next one was not brought up.
        async let next = dive.ask(.init(title: "Delete it?", grave: false, patience: 0.5))
        #expect(await soon { dive.question != nil })
        phone.ask("yes", call: person)
        #expect(await next == nil)
    }

    @Test func whoMissesTheTextGetsACall() async {
        phone.kit = { [weak self] in self?.kit() }
        async let first = dive.ask(push)
        #expect(await soon { stand.texts.count == 1 })
        await wait(0.6)
        // Only when the person has switched it on.
        #expect(stand.requests("/calls").isEmpty)
        away.rings = true
        #expect(await soon { stand.requests("/calls").count == 1 })
        stand.text("yes")
        #expect(await first == true)
        #expect(await soon { stand.requests("/end").count == 1 })
        // Who writes back has the phone in their hand.
        async let second = dive.ask(delete)
        #expect(await soon { stand.texts.contains { $0.hasPrefix("Codex asks") } })
        await wait(0.1)
        stand.text("hmm, nice")
        await wait(0.7)
        #expect(stand.requests("/calls").count == 1 && dive.open == 1)
        dive.reply(false)
        #expect(await second == false)
    }

    private func kit() -> LiveKit { LiveKit(settings: "AGENT_NAME=fastdive-1\nLIVEKIT_URL=\(stand.address)\nLIVEKIT_API_KEY=k\nLIVEKIT_API_SECRET=s\n")! }

    @Test func aCallThatNobodyTakesEnds() async {
        async let answer = dive.ask(.init(title: "Push to main?", patience: 30))
        #expect(await soon { dive.question != nil })
        let question = dive.question!
        let ring = Task { await phone.ring(about: question, through: kit()) }
        #expect(await soon { !stand.requests("/events").isEmpty })
        let call = stand.requests("/calls")[0]
        #expect(call.body["destination"] as? String == "+14155550132" && call.body["remote_participant_identity"] as? String == "agent-1")
        #expect(call.headers["authorization"] == "Bearer ftk_test" && stand.requests("/end").isEmpty)
        // Somebody answers at the Mac, so the phone has no reason to ring on.
        dive.reply(false)
        #expect(await answer == false)
        await ring.value
        #expect(stand.requests("/end").count == 1 && stand.requests("/DeleteRoom").count == 1)
    }

    @Test func aBusyLineDoesNotRing() async {
        stand.callStatus = 409
        async let answer = dive.ask(.init(title: "Push to main?", patience: 30))
        #expect(await soon { dive.question != nil })
        await phone.ring(about: dive.question!, through: kit())
        #expect(phone.trouble == "The line is busy." && stand.requests("/calls").count == 1 && stand.requests("/DeleteRoom").count == 1)
        #expect(dive.open == 1)
        dive.reply(false)
        #expect(await answer == false)
    }
}

/// Which question an answer by text means.
@MainActor
struct LettersTests {
    private func question(_ n: Int) -> Dive.Question { .init(n: n, title: "Q\(n)?", detail: "", grave: true, outside: true) }

    /// What a text means, in short.
    private func means(_ letters: Letters, _ text: String, _ waiting: [Dive.Question], after: Double = 10) -> String {
        switch letters.meaning(of: text, at: Date() + after, waiting: waiting) {
        case .other: "other"
        case .again: "again"
        case .answer(let letter, let yes): "\(letter.question.n) \(yes)"
        case .late(let letter): "late \(letter.question.n)"
        case .unclear(let open): "unclear \(open.map(\.question.n))"
        }
    }

    @Test func onlyAClearYesCounts() {
        var letters = Letters()
        let q = question(1), letter = letters.add(q)
        #expect(means(letters, "yes", [q]) == "unclear [1]")
        letters.went([letter], true)
        for yes in ["yes", "Yes!", "y", "Go ahead", "haan", "yes \(letter.number)", "\(letter.number) yes"] { #expect(means(letters, yes, [q]) == "1 true", "\(yes)") }
        for no in ["no", "No, don’t", "stop", "ok but not now", "no \(letter.number)"] { #expect(means(letters, no, [q]) == "1 false", "\(no)") }
        for odd in ["ok", "ok \(letter.number)", "nice", "got it", "I see", "yes 5", "yes for 200 dollars"] { #expect(means(letters, odd, [q]) == "unclear [1]", "\(odd)") }
        for other in ["what does it cost", "yes and then also open the second one", "open Safari", ""] { #expect(means(letters, other, [q]) == "other", "\(other)") }
        #expect(means(letters, "yes", [q], after: 1) == "unclear [1]")
    }

    /// It wrote something else since then, which the yes can be about too.
    @Test func aYesToAnotherTextIsNone() {
        var letters = Letters()
        let q = question(1), letter = letters.add(q)
        letters.went([letter], true)
        letters.said = Date() + 1
        #expect(means(letters, "yes", [q]) == "unclear [1]")
        #expect(means(letters, "yes \(letter.number)", [q]) == "1 true")
    }

    @Test func anAnswerStaysWithItsQuestion() {
        var letters = Letters()
        let (a, b) = (question(1), question(2))
        let first = letters.add(a)
        letters.went([first], true)
        let second = letters.add(b)
        letters.went([second], true)
        #expect(first.plain && !second.plain && first.number != second.number)
        #expect(means(letters, "yes", [a, b]) == "unclear [1, 2]")
        #expect(means(letters, "yes \(second.number)", [a, b]) == "2 true")
        // The first is over. A yes without its number may still mean that one.
        #expect(means(letters, "yes", [b]) == "unclear [2]")
        #expect(means(letters, "yes \(first.number)", [b]) == "late 1")
        // The second came and went, and the person may have read only that.
        #expect(means(letters, "yes", [a]) == "unclear [1]")
        #expect(means(letters, "yes", []) == "late 2")
    }

    @Test func whatDidNotArriveWasNeverAsked() {
        var letters = Letters()
        let q = question(1), letter = letters.add(q)
        letters.went([letter], false)
        #expect(means(letters, "yes", [q]) == "other" && letters.all.isEmpty)
    }

    /// "Shall I send it to Mary too?" is no question with a card, and a yes to it is a request.
    @Test func aYesCanBeForItsLastWords() {
        var letters = Letters()
        let q = question(1), letter = letters.add(q)
        letters.went([letter], true)
        letters.answered(q, true)
        #expect(means(letters, "yes", []) == "again" && means(letters, "no", []) == "late 1")
        letters.said = Date() + 1
        #expect(means(letters, "yes", []) == "other")
    }
}
