import AppKit
@testable import Fastdive
import FastdiveKit
import Foundation
import SwiftUI
import Testing

/// What is kept of a request, on a Mac that is only played. See `Trial`.
@MainActor
@Suite(.serialized)
final class HistoryTests {
    private let mac = Trial()
    private let dive: Dive
    private let history: History
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fastdive-history-\(UUID().uuidString)")
    private let store = UserDefaults(suiteName: "fastdive-history-test")!
    private var file: URL { folder.appending(path: "history.jsonl") }
    private var opened = 0

    init() {
        store.removePersistentDomain(forName: "fastdive-history-test")
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        history = History(dive, in: folder.appending(path: "history.jsonl"), store: store)
        history.open = { [unowned self] in opened += 1 }
        dive.connect()
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private var last: Deed? { history.ledger.deeds.last }

    private func soon(_ seconds: Double = 8, _ so: () -> Bool) async -> Bool {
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

    private func ask(_ text: String, _ steps: String) async {
        let count = mac.requests.count
        hear("Fastdive, \(text)")
        #expect(await soon { mac.requests.count == count + 1 })
        mac.calls("act", #"{"steps":[\#(steps)]}"#)
    }

    private final class Friend: Caller {
        var ended: [String] = []
        let here = true
        func says(_ text: String) {}
        func asks(_ question: String, _ detail: String, grave: Bool) {}
        func ends(_ text: String) { ended.append(text) }
    }

    // MARK: Requests

    @Test func aRequestIsKeptWithItsStepsAndItsEnd() async {
        await ask("write my list", #"{"do":"click","id":1},{"do":"type","text":"Milk, bread, and a long line that no label has room for"}"#)
        #expect(await soon { last?.acts.count == 2 })
        mac.ends("It is in your notes.")
        #expect(last?.asked == "write my list" && last?.from == .mac && last?.end == .done && last?.words == "It is in your notes.")
        guard case .step("Click New Note", "", _, nil)? = last?.acts.first, case .step(let name, let text, _, nil)? = last?.acts.last else { return #expect(Bool(false), "\(String(describing: last))") }
        #expect(name == "Type “Milk, bread, and a long line…”" && text == "Milk, bread, and a long line that no label has room for")
        // It is on the disk already, not only when the app quits.
        #expect(Ledger(file).deeds.map(\.report) == history.ledger.deeds.map(\.report))
    }

    @Test func roomTalkLeavesNoTrace() async {
        await ask("write my list", #"{"do":"click","id":1}"#)
        #expect(await soon { last?.acts.count == 1 })
        mac.ends("Done.")
        hear("open the door for Ravi")
        #expect(await soon { mac.requests.count == 2 })
        #expect(history.ledger.deeds.count == 2)
        mac.ends("aside")
        #expect(await soon { history.ledger.deeds.count == 1 })
        #expect(last?.asked == "write my list" && Ledger(file).deeds.map(\.asked) == ["write my list"])
        #expect((try? String(contentsOf: file, encoding: .utf8))?.contains("Ravi") == false)
    }

    @Test func aStepThatNeverRanIsThereWithoutItsText() async {
        mac.screen["nodes"] = [["i": 3, "r": "AXTextField", "s": "AXSecureTextField", "n": "Password", "x": 10, "y": 10, "w": 80, "h": 20]]
        await ask("sign me in", #"{"do":"click","id":99},{"do":"type","text":"hunter2"}"#)
        #expect(await soon { last?.acts.isEmpty == false })
        #expect(last?.acts == [.step("Click", text: "", app: last?.apps.first ?? "", why: "there is no control 99 in the latest list")] && last?.failed == true)
        #expect(mac.steps.isEmpty)
    }

    @Test(arguments: [true, false])
    func aQuestionIsKeptWithItsAnswer(_ yes: Bool) async {
        await ask("order it", #"{"do":"click","id":2,"risky":true,"about":"pays 499 rupees to Amazon"}"#)
        #expect(await soon { dive.question != nil })
        // It counts before there is an answer.
        #expect(last?.acts == [.question("Pay or order?", detail: "Place Order", about: "pays 499 rupees to Amazon", who: "", yes: nil, how: nil)])
        hear(yes ? "Yes, go ahead." : "No, don’t.")
        #expect(last?.acts.first == .question("Pay or order?", detail: "Place Order", about: "pays 499 rupees to Amazon", who: "", yes: yes, how: .voice))
        #expect(last?.refused == !yes)
        if yes { #expect(await soon { last?.acts.count == 2 }) }
    }

    @Test func aClickAndATextAreToldApart() async {
        await ask("order it", #"{"do":"click","id":2}"#)
        #expect(await soon { dive.question != nil })
        dive.reply(false, by: .click)
        #expect(last?.acts.first == .question("Pay or order?", detail: "Place Order", about: "", who: "", yes: false, how: .click))
        dive.stop()
        mac.ends("")
        #expect(await soon { dive.free })

        let phone = Phone(dive)
        #expect(dive.take("order it again", from: phone) == nil)
        #expect(await soon { mac.requests.count == 2 })
        mac.calls("act", #"{"steps":[{"do":"click","id":2}]}"#)
        #expect(await soon { dive.question != nil })
        dive.reply(true)
        #expect(last?.from == .text && last?.acts.first == .question("Pay or order?", detail: "Place Order", about: "", who: "", yes: true, how: .text))
    }

    @Test func somethingElseThatAsksIsARoutine() async {
        let friend = Friend()
        #expect(dive.take("check my mail", from: friend) == nil)
        #expect(await soon { last?.asked == "check my mail" })
        #expect(last?.from == .routine)
    }

    @Test func stopIsAnEndAndTheLastStepStillCounts() async {
        mac.slow = true
        await ask("write a list", #"{"do":"click","id":1}"#)
        #expect(await soon { !mac.steps.isEmpty })
        hear("stop")
        #expect(last?.end == .stopped && last?.acts.isEmpty == true)
        mac.go()
        #expect(await soon { last?.acts.count == 1 })
        #expect(last?.end == .stopped)
    }

    @Test func aRequestThatWasSpokenIntoIsLeft() async {
        mac.slow = true
        await ask("write a list", #"{"do":"click","id":1}"#)
        #expect(await soon { !mac.steps.isEmpty })
        hear("Fastdive, add bread to it")
        #expect(await soon { mac.requests.count == 2 })
        #expect(history.ledger.deeds.map(\.end) == [.left, nil] && last?.asked == "add bread to it")
    }

    @Test func questionsOfOtherPartsAreKeptToo() async {
        async let answer = dive.ask(.init(title: "Push to main?", detail: "git push origin main", who: "Claude Code"))
        #expect(await soon { dive.question != nil })
        hear("yes")
        #expect(await answer == true)
        #expect(last?.from == .app && last?.title == "Claude Code: Push to main?" && last?.end == .done)
        #expect(last?.acts == [.question("Push to main?", detail: "git push origin main", about: "", who: "Claude Code", yes: true, how: .voice)])
        #expect(await dive.ask(.init(title: "Delete the branch?", patience: 0.1)) == nil)
        #expect(history.ledger.deeds.count == 2 && last?.acts == [.question("Delete the branch?", detail: "", about: "", who: "", yes: nil, how: nil)] && last?.end == .done)
    }

    // MARK: Looking back

    @Test(arguments: ["Fastdive, what did you do?", "show me what you did"])
    func itTellsWhatItDid(_ words: String) async {
        await ask("write my list", #"{"do":"click","id":1}"#)
        #expect(await soon { last?.acts.count == 1 })
        mac.ends("It is in your notes.")
        hear(words)
        #expect(opened == 1 && mac.requests.count == 1)
        #expect(dive.words.contains("“write my list”") && dive.words.contains("Click New Note") && dive.words.contains("It is in your notes."))
        // That is no request to look back at.
        #expect(history.ledger.deeds.count == 1 && last?.words == "It is in your notes.")
        #expect(history.recent(5).contains("write my list"))
    }

    @Test func otherQuestionsGoToClaude() async {
        hear("Fastdive, what did you do with the file")
        #expect(await soon { mac.requests.count == 1 })
        #expect(opened == 0)
    }

    @Test func lookingBackInTheMiddleKeepsTheRequest() async {
        mac.slow = true
        await ask("write a list", #"{"do":"click","id":1}"#)
        #expect(await soon { !mac.steps.isEmpty })
        hear("Fastdive, what did you do")
        #expect(opened == 1 && history.ledger.deeds.count == 1 && last?.end == nil)
    }

    // MARK: Off, and gone

    @Test func offKeepsNothing() async {
        history.on = false
        await ask("write my list", #"{"do":"click","id":1}"#)
        #expect(await soon { mac.steps.count == 1 })
        mac.ends("Done.")
        #expect(history.ledger.deeds.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        #expect(store.object(forKey: "history") as? Bool == false)
        // Without a history, that is a question like any other.
        hear("Fastdive, what did you do")
        #expect(await soon { mac.requests.count == 2 })
    }

    @Test func clearLeavesNothingBehind() async {
        await ask("write my list", #"{"do":"click","id":1}"#)
        #expect(await soon { last?.acts.count == 1 })
        history.clear()
        mac.ends("It is in your notes.")
        #expect(history.ledger.deeds.isEmpty && (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) == [])
    }

    // MARK: The file

    private func deed(_ asked: String, days: Double = 0) -> Deed { Deed(at: Date(timeIntervalSinceNow: -days * 86400), asked: asked, end: .done) }

    @Test func onlyThisAccountCanReadTheFile() throws {
        let ledger = Ledger(file)
        ledger.put(deed("one"))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        // Somebody opened it up, and the next line closes it again.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        ledger.put(deed("two"))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func aLineThatBrokeInTheMiddleTakesNothingWithIt() throws {
        let ledger = Ledger(file)
        ledger.put(deed("one"))
        ledger.put(deed("two"))
        let whole = try Data(contentsOf: file)
        // The app died at any byte of the second line.
        let start = whole.firstIndex(of: 10)! + 1
        for end in stride(from: start, to: whole.count, by: 7) {
            try whole[..<end].write(to: file)
            let after = Ledger(file)
            #expect(after.deeds.map(\.asked) == ["one"])
            after.put(deed("three"))
            #expect(Ledger(file).deeds.map(\.asked) == ["one", "three"])
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["history.jsonl"])
    }

    @Test func aHalfWrittenNewFileIsNotTakenForTheOldOne() throws {
        Ledger(file).put(deed("one"))
        try Data("{\"id\"".utf8).write(to: file.appendingPathExtension("new"))
        #expect(Ledger(file).deeds.map(\.asked) == ["one"] && !FileManager.default.fileExists(atPath: file.path + ".new"))
    }

    @Test func oldRequestsGoAfterAMonth() throws {
        let ledger = Ledger(file)
        ledger.put(deed("old", days: 31))
        ledger.put(deed("young", days: 29))
        #expect(ledger.deeds.map(\.asked) == ["young"])
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("\"old\""))
    }

    @Test func theFileStaysSmall() throws {
        let ledger = Ledger(file, most: 4000)
        for i in 0..<200 { ledger.put(deed("request \(i)")) }
        #expect(try Data(contentsOf: file).count <= 8000 && ledger.deeds.last?.asked == "request 199" && ledger.deeds.count > 5)
        #expect(Ledger(file, most: 4000).deeds.last?.asked == "request 199")
    }

    // MARK: Masks

    @Test(arguments: [
        ("the password is correct horse battery staple", "battery staple"), ("DB_PASS=hunter22 make", "hunter22"), ("REDIS_AUTH=abcde run", "abcde"),
        ("pay with 4111 1111 1111 1111 please", "4111"), ("5500-0000-0000-0004", "5500"), ("card 378282246310005", "3782"), ("my code is 482913", "482913"), ("the OTP is 4821", "4821"), ("code 4 8 2 9", "4 8 2 9"),
        ("G-code: 482-913", "482"), ("type 482 913 there", "482 913"), ("the password is hunter2, type it", "hunter2"), ("password: swordfish", "swordfish"), ("my pin 1234", "1234"), ("cvv 123", "123"),
        ("export KEY=sk-ant-api03-abcdefGHIJKL", "abcdef"), ("ghp_16C7e42F292c6912E7710c838347Ae178B4a", "16C7"), ("AKIAIOSFODNN7EXAMPLE", "IOSF"), ("https://x.co/a?token=abc123", "abc123"),
        ("a8f5f167f44f4964e6c998dee827110c", "a8f5"), ("Passw0rd!23", "Passw"), ("123-45-6789", "6789"), ("DE89 3704 0044 0532 0130 00", "3704"), ("mera password hunter2 hai", "hunter2"),
    ])
    func secretsAreMasked(_ text: String, _ secret: String) {
        #expect(!Mask.hide(text).contains(secret) && Mask.hide(text).contains(Mask.dots), "\(Mask.hide(text))")
    }

    @Test(arguments: [
        "order 3 kg of rice for 499 rupees", "the meeting is on 2026-12-25 at 15:30", "call +1 415 555 0132", "call +91 98765 43210", "open https://fastdive.velofy.co/install.sh", "the total is 1,250,000.50", "₹150000",
        "error code 404", "Q3 report for 2026", "write to anish@example.com", "room 1204, floor 12", "password manager", "/Users/me/Documents/report-2026-12-25-final.pdf",
        "The file has 48213 rows", "Click Place Order", "मुझे 5 किलो चावल चाहिए",
    ])
    func otherWordsStay(_ text: String) { #expect(Mask.hide(text) == text) }

    @Test func aNumberIsNotCutBeforeItIsMasked() {
        let text = String(repeating: "a ", count: 95) + "4111 1111 1111 1111"
        #expect(!Mask.hide(text, most: 200).contains("4111"))
        #expect(Mask.hide(address: "https://me:pw@x.co/a/b?key=1#top") == "https://x.co/a/b")
    }

    @Test func whatIsTypedIsMaskedInTheNameToo() async {
        await ask("fill in the number", #"{"do":"type","text":"4111 1111 1111 1111"}"#)
        #expect(await soon { last?.acts.count == 1 })
        #expect(try! !String(contentsOf: file, encoding: .utf8).contains("4111"))
    }

    // MARK: Words

    @Test func aReportHasAllOfIt() {
        let deed = Deed(from: .text, asked: "order milk", acts: [
            .step("Open Safari", text: "", app: "Safari", why: nil), .question("Pay or order?", detail: "Place Order", about: "pays 80 rupees", who: "", yes: false, how: .text),
            .step("Click Buy", text: "", app: "Safari", why: "that control is gone"),
        ], words: "I left it.", end: .done)
        #expect(deed.report.hasSuffix("by text\nAsked: order milk\n1. Open Safari (Safari)\nQuestion: Pay or order? Place Order; pays 80 rupees\n   You said no by text\n2. Click Buy (Safari)\n   Did not work: that control is gone\nDone: I left it."))
        #expect(deed.told.contains("you texted: “order milk”. I did this: Open Safari, Click Buy. “Click Buy” did not work: that control is gone. I asked “Pay or order?” about “Place Order”, and you said no by text. At the end I said: I left it."))
        #expect(deed.has("MILK") && deed.has("place order") && deed.has("gone") && !deed.has("bread"))
    }
}
