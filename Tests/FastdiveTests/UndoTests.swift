@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// "Undo that" from the voice to the steps, on a Mac that is only played. What it takes back and what
/// not is checked in the engine, see `checks.rt`.
@MainActor
@Suite(.serialized)
final class UndoTests {
    private let mac = Trial()
    private let dive: Dive
    private let history: History
    private let folder = FileManager.default.temporaryDirectory.appending(path: "fastdive-undo-\(UUID().uuidString)")
    private let store = UserDefaults(suiteName: "fastdive-undo-test")!
    private var file: URL { folder.appending(path: "history.jsonl") }

    init() {
        store.removePersistentDomain(forName: "fastdive-undo-test")
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        history = History(dive, in: folder.appending(path: "history.jsonl"), store: store)
        dive.connect()
        city("Pune")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func city(_ value: String) {
        mac.screen["nodes"] = [["i": 1, "r": "AXTextField", "n": "City", "v": value, "x": 10, "y": 10, "w": 80, "h": 20]]
    }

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

    /// Fastdive writes another city into the field.
    private func moves() async {
        hear("Fastdive, make it Goa")
        #expect(await soon { mac.requests.count == 1 })
        mac.onStep = { [unowned self] in city($0.text ?? "") }
        mac.calls("act", #"{"steps":[{"do":"type","id":1,"text":"Goa","replace":true}]}"#)
        #expect(await soon { mac.steps.count == 1 && mac.sent.last?["type"] as? String == "control_response" })
        mac.ends("It is Goa now.")
        #expect(await soon { dive.words == "It is Goa now." })
    }

    private var field: String { ((mac.screen["nodes"] as? [[String: Any]])?.first?["v"] as? String) ?? "" }

    @Test(arguments: ["Undo that.", "Fastdive, undo that", "wapas karo", "No, that was wrong, put it back."])
    func itPutsTheFieldBack(_ words: String) async {
        await moves()
        hear(words)
        #expect(await soon { dive.words == (words == "wapas karo" ? "City phir pehle jaisa hai." : "City is as before.") })
        #expect(field == "Pune" && mac.requests.count == 1 && mac.steps.count == 2 && mac.steps.last == "Put back City")
    }

    /// Without its name, after they typed something, the model gets the words and what Fastdive did.
    @Test func itMayBeAboutTheirOwnWork() async {
        await moves()
        mac.touched = true
        hear("Undo that.")
        #expect(await soon { mac.requests.count == 2 })
        #expect(mac.steps.count == 1 && mac.requests.last?.contains("can be about that") == true && mac.requests.last?.hasSuffix("Request: Undo that.") == true)
    }

    @Test func itsNameMeansItsOwnWork() async {
        await moves()
        mac.touched = true
        hear("Fastdive, undo that")
        #expect(await soon { mac.steps.count == 2 && dive.free })
        #expect(field == "Pune" && mac.requests.count == 1)
    }

    /// The history tells that it was undone, but the old text was never said, so it is nowhere on the disk.
    @Test func theHistoryKeepsNoOldText() async {
        await moves()
        hear("undo that")
        #expect(await soon { mac.steps.count == 2 && dive.free })
        #expect(history.ledger.deeds.last?.acts.first == .step("Put back City", text: "", app: history.ledger.deeds.last?.apps.first ?? "", why: nil))
        let kept = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        #expect(kept.contains("Put back City") && kept.contains("City is as before.") && !kept.contains("Pune"))
    }

    @Test func thePhoneTakesBackOnlyItsOwn() async {
        await moves()
        #expect(await soon { dive.free })
        #expect(dive.take("undo that", from: Phone(dive)) == nil)
        #expect(await soon { dive.words == "The last thing I did was for somebody else, so I leave it alone." })
        #expect(field == "Goa" && mac.steps.count == 1 && mac.requests.count == 1)
    }
}
