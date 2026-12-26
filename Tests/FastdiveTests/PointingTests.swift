@testable import Fastdive
@testable import FastdiveKit
import Foundation
import Testing

/// What people point at while they talk, in whole requests on a Mac that is only played. See `Trial`.
@MainActor
@Suite(.serialized)
struct PointingTests {
    private let mac = Trial()
    private let dive: Dive

    init() {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        dive.connect()
    }

    private func soon(_ so: () -> Bool) async -> Bool {
        let last = Date() + 2
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// The live words, and where the pointer is as each of them comes up.
    private func say(_ words: [(String, CGFloat)]) -> String {
        dive.voice.began = Date()
        var text = ""
        for (word, x) in words {
            text += (text.isEmpty ? "" : " ") + word
            mac.pointer = CGPoint(x: x, y: 5)
            dive.voice.onWords?(text)
        }
        return text
    }

    private var pointed: [String] { (mac.pointed ?? []).map { "\($0.word) \(Int($0.at?.x ?? -1))" } }

    @Test func thisAndHereAreTwoPlaces() async {
        dive.voice.onEnd?(say([("Fastdive,", 0), ("move", 10), ("this", 100), ("over", 200), ("here", 300)]))
        #expect(await soon { mac.requests.count == 1 } && pointed == ["this 100", "here 300"])
        // The next request begins anew, and one that does not point tells nothing.
        mac.ends("Done.")
        #expect(await soon { dive.phase == .idle || dive.words == "Done." })
        dive.voice.onEnd?(say([("Fastdive,", 0), ("write", 10), ("a", 20), ("poem", 30)]))
        #expect(await soon { mac.requests.count == 2 } && mac.pointed == [])
    }

    /// They take a breath in the middle, and Fastdive has already begun.
    @Test func aBreathKeepsThePlace() async {
        dive.voice.onEnd?(say([("Fastdive,", 0), ("move", 10), ("this", 100)]))
        #expect(await soon { mac.requests.count == 1 } && pointed == ["this 100"])
        dive.voice.onEnd?(say([("over", 200), ("here", 300)]))
        #expect(await soon { mac.requests.last?.hasSuffix("Request: move this over here") == true } && pointed == ["this 100", "here 300"])
    }

    /// After a step the pointer is where Fastdive has put it, and nobody points with it.
    @Test func itsOwnHandPointsAtNothing() async {
        dive.voice.onEnd?(say([("Fastdive,", 0), ("click", 10), ("this", 100)]))
        #expect(await soon { mac.requests.count == 1 })
        mac.calls("act", #"{"steps":[{"do":"click","id":1}]}"#)
        #expect(await soon { mac.steps.count == 1 && mac.sent.last?["type"] as? String == "control_response" })
        // The look after a step is not about that.
        #expect(mac.pointed == nil)
        mac.ends("Done.")
        dive.voice.onEnd?(say([("Fastdive,", 100), ("what", 100), ("is", 100), ("this", 100)]))
        #expect(await soon { mac.requests.count == 2 } && mac.pointed == [])
        mac.ends("A note.")
        dive.voice.onEnd?(say([("Fastdive,", 100), ("and", 100), ("what", 200), ("is", 300), ("this", 400)]))
        #expect(await soon { mac.requests.count == 3 } && pointed == ["this 400"])
    }

    private final class Phone: Caller {
        let here: Bool
        var last = ""
        init(here: Bool) { self.here = here }
        func says(_ text: String) {}
        func asks(_ question: String, _ detail: String, grave: Bool) {}
        func ends(_ text: String) { last = text }
    }

    /// Who is on the phone points at nothing, and a routine that starts by itself does not either.
    @Test(arguments: [false, true]) func nobodyPointsFromElsewhere(_ here: Bool) async {
        mac.pointer = CGPoint(x: 100, y: 5)
        mac.pointed = [.init(word: "old", at: nil, app: 0)]
        let phone = Phone(here: here)
        #expect(dive.take("what is this", from: phone) == nil)
        #expect(await soon { mac.requests.count == 1 } && mac.pointed == nil)
        mac.ends("A note.")
        #expect(await soon { phone.last == "A note." })
    }

    /// The history hides numbers of every kind. In a selection they may be what the request is about.
    @Test func aSelectionKeepsItsNumbersAndHidesItsKeys() {
        let hide = { Mask.hide($0, most: 5000, numbers: false) }
        for text in ["Call 9876543210 before six.", "Invoice 20261226, 482 910 pieces", "Dear Paul, thank you!"] { #expect(hide(text) == text) }
        #expect(!hide("The password is mango tree. Bye.").contains("mango") && hide("The password is mango tree. Bye.").hasSuffix(" Bye."))
        #expect(hide("OTP 482910, card 4111 1111 1111 1111") == "OTP ••••, card ••••")
        #expect(hide("API_KEY=sk-abcdefghijklmnop1234 and more") == "API_KEY=•••• and more")
        #expect(Mask.hide("Call 9876543210 now") == "Call •••• now")
    }
}
