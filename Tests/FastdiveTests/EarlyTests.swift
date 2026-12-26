import AVFoundation
@testable import Fastdive
import FastdiveKit
import Foundation
import Testing

/// What runs while somebody still speaks. The readings are those of a recorded voice.
@MainActor
@Suite(.serialized)
struct EarlyTests {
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

    private func calm() async { try? await Task.sleep(for: .milliseconds(80)) }

    /// The first live words, and then what the sound is read as while it goes on.
    private func say(_ readings: String...) {
        dive.voice.began = Date()
        dive.voice.onWords?(readings[0])
        for text in readings { dive.voice.onRead?(text) }
    }

    private static let both = ["Fastdive, open Safari", "Fastdive, open Safari and go", "Fastdive, open Safari and go to velofy.co", "Fastdive, open Safari and go to velofy.co, and then look"]
    private static let price = "Fastdive, open Safari and go to velofy.co, and then look for the price of the Pro plan."

    private func sayBoth() async {
        dive.voice.began = Date()
        dive.voice.onWords?(Self.both[0])
        for text in Self.both { dive.voice.onRead?(text) }
        #expect(await soon { mac.steps == ["Open Safari", "Open velofy.co"] })
        await calm()
    }

    @Test func theFirstStepsRunWhileThePersonStillSpeaks() async {
        var notes: [String] = []
        dive.onNote.append {
            switch $0 {
            case .asked(let text, _): notes.append(text)
            case .step(let label, _, let why): notes.append(label + (why ?? ""))
            default: break
            }
        }
        await sayBoth()
        // They see their own words, and their hands stay free. Nobody has asked for anything yet.
        #expect(dive.phase == .listening && dive.words.hasPrefix("open Safari") && notes.isEmpty && mac.requests.isEmpty)
        // Nothing more can run early, so it stops reading that closely.
        dive.voice.onRead?("Fastdive, open Safari and go to velofy.co, and then look for the price")
        #expect(!dive.voice.close)
        dive.voice.onEnd?(Self.price)
        #expect(await soon { mac.requests.count == 1 })
        #expect(mac.requests[0].contains("did the start of this request already: Open Safari, Open https://velofy.co") && mac.requests[0].hasSuffix("look for the price of the Pro plan."))
        #expect(notes == [String(Self.price.dropFirst(10)), "Open Safari", "Open velofy.co"] && dive.latest?.label == "Open velofy.co")
        // Claude opens it all the same, and it does not open twice.
        mac.calls("act", #"{"steps":[{"do":"open_url","text":"https://velofy.co"},{"do":"scroll","amount":5}]}"#)
        #expect(await soon { mac.steps == ["Open Safari", "Open velofy.co", "Scroll down"] })
    }

    /// At a short silence Claude starts on the words, and it sees what has run.
    @Test func theHeldGuessKnowsWhatRan() async {
        await sayBoth()
        dive.voice.onPause?(Self.price)
        #expect(await soon { mac.requests.count == 1 } && mac.requests[0].contains("did the start of this request already"))
        dive.voice.onEnd?(Self.price)
        await calm()
        #expect(mac.requests.count == 1 && mac.steps.count == 2 && dive.phase == .working)
    }

    /// Only plain words, so nobody has to think.
    @Test func theRestIsPlainToo() async {
        await sayBoth()
        dive.voice.onEnd?("Fastdive, open Safari and go to velofy.co, and then scroll down.")
        #expect(await soon { mac.steps == ["Open Safari", "Open velofy.co", "Scroll down"] } && mac.requests.isEmpty)
        #expect(await soon { dive.phase != .working })
        // The next request begins anew.
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive, open Safari")
        dive.voice.onEnd?("Fastdive, open Safari")
        #expect(await soon { mac.steps.count == 4 } && mac.steps.last == "Open Safari")
    }

    @Test(arguments: [
        ["Fastdive, open Safari", "Fastdive, open Safari, no", "Fastdive, open Safari, no, Chrome", "Fastdive, open Safari, no, Chrome, and go to the news"],
        ["Fastdive, open Notes", "Fastdive, open Notes and", "Fastdive, open Notes and Numbers"],
        ["Fastdive, don't open Safari", "Fastdive, don't open Safari and close", "Fastdive, don't open Safari and close this window"],
        ["Fastdive, if I open Safari", "Fastdive, if I open Safari and go", "Fastdive, if I open Safari and go to velofy.co, does it load"],
        ["Fastdive, she said", "Fastdive, she said open Safari and go", "Fastdive, she said open Safari and go to velofy.co and look"],
        ["Fastdive, open Safari", "Fastdive, open Safari and no", "Fastdive, open Safari and no wait, open Notes"],
        ["Fastdive, send it", "Fastdive, send it and open Safari and go", "Fastdive, send it and open Safari and go to velofy.co"],
    ])
    func theseWaitForAllTheWords(_ readings: [String]) async {
        dive.voice.began = Date()
        dive.voice.onWords?(readings[0])
        for text in readings { for _ in 0..<2 { dive.voice.onRead?(text) } }
        await calm()
        #expect(mac.steps.isEmpty && dive.phase == .listening)
    }

    enum Not: CaseIterable { case focused, shared, called, careful, shown, unheard, talk }

    @Test(arguments: Not.allCases)
    func theseMayNotBeginEarly(_ why: Not) async {
        switch why {
        case .focused: dive.formal = true
        case .shared: mac.shared = true
        case .called: (mac.call, mac.shared) = (true, true)
        case .careful: dive.careful = true
        case .shown: dive.show = true
        case .unheard, .talk: break
        }
        // Without the name, and in talk with somebody else.
        let start = why == .focused || why == .talk ? "so then " : why == .unheard ? "" : "Fastdive, "
        dive.voice.began = Date()
        for text in ["open Safari", "open Safari and go", "open Safari and go to velofy.co and look"] {
            if why != .unheard { dive.voice.onWords?(start + text) }
            dive.voice.onRead?(start + text)
        }
        await calm()
        #expect(mac.steps.isEmpty)
    }

    @Test func escapeEndsWhatBeganEarly() async {
        var notes: [String] = []
        dive.onNote.append {
            switch $0 {
            case .asked(let text, _): notes.append("asked " + text)
            case .step(let label, _, _): notes.append(label)
            case .done(let text, _): notes.append(text)
            default: break
            }
        }
        mac.slow = true
        say("Fastdive, open Safari", "Fastdive, open Safari and go", "Fastdive, open Safari and go to velofy.co and look")
        #expect(await soon { mac.steps == ["Open Safari"] })
        dive.watch.onEscape?()
        mac.go()
        await calm()
        #expect(mac.steps == ["Open Safari"] && dive.phase != .listening && mac.requests.isEmpty)
        #expect(notes == ["asked open Safari", "Open Safari", "Stopped."])
        // What comes late changes nothing.
        dive.voice.onRead?("Fastdive, open Safari and go to velofy.co and look for")
        await calm()
        #expect(mac.steps.count == 1)
    }

    /// They take it back with their last words.
    @Test func theLastWordsCanTakeItBack() async {
        await sayBoth()
        dive.voice.onEnd?("Fastdive, open Safari and go to velofy.co, and then look for, no, stop.")
        #expect(await soon { dive.words == "Stopped." } && mac.requests.isEmpty && mac.steps.count == 2)
    }

    /// The words end in the middle of the first step.
    @Test func theRequestWaitsForTheStep() async {
        mac.slow = true
        say("Fastdive, open Safari", "Fastdive, open Safari and go")
        #expect(await soon { mac.steps == ["Open Safari"] })
        dive.voice.onEnd?("Fastdive, open Safari and go to velofy.co")
        await calm()
        #expect(mac.steps.count == 1 && dive.phase == .working)
        mac.slow = false
        mac.go()
        #expect(await soon { mac.steps == ["Open Safari", "Open velofy.co"] } && mac.requests.isEmpty)
    }

    /// Reads recorded sentences as a call would bring them, and tells when each step ran. No microphone, no
    /// screen and no Claude: `FASTDIVE_SAID` is a folder of 16-bit recordings with one channel.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FASTDIVE_SAID"] != nil))
    func measure() async throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["FASTDIVE_SAID"]!)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "wav" }).sorted(by: { $0.path < $1.path }) {
            let mac = Trial(), voice = Voice(phone: true), dive = Dive(trial: mac, voice: voice)
            mac.apps = ["Notes", "Safari", "Google Chrome", "Numbers", "Music", "Slack"]
            (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
            dive.connect()
            await voice.prepare()
            await voice.warm()
            voice.start(names: ["Fastdive"] + mac.apps)
            let wave = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
            #expect(Int(wave.fileFormat.sampleRate) == voice.rate)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: wave.processingFormat, frameCapacity: AVAudioFrameCount(wave.length)))
            try wave.read(into: buffer)
            let sound = Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2) + Data(count: voice.rate * 2 * 5 / 2)
            let chunk = voice.rate / 50 * 2, began = Date()
            var told = (steps: 0, requests: 0), lines = ["=== \(file.lastPathComponent), \(String(format: "%.2f", Double(wave.length) / Double(voice.rate))) s"]
            func look() {
                let now = String(format: "%5.2f", Date().timeIntervalSince(began))
                while told.steps < mac.steps.count { (told.steps, lines) = (told.steps + 1, lines + ["\(now) step \(mac.steps[told.steps])"]) }
                while told.requests < mac.requests.count { (told.requests, lines) = (told.requests + 1, lines + ["\(now) request \(mac.requests[told.requests].components(separatedBy: "Request: ").last ?? "")"]) }
            }
            for i in stride(from: 0, to: sound.count, by: chunk) {
                while Date().timeIntervalSince(began) < Double(i) / Double(voice.rate * 2) {
                    look()
                    try? await Task.sleep(for: .milliseconds(3))
                }
                voice.feed(sound[i..<min(i + chunk, sound.count)])
            }
            look()
            let cut = mac.sent.filter { ($0["request"] as? [String: Any])?["subtype"] as? String == "interrupt" }.count
            print((lines + ["      \(cut) interrupted, in the end: \(dive.words)"]).joined(separator: "\n"))
            voice.stop()
            dive.stop()
        }
    }

    // What a review of this found

    /// Manners in the middle do not make it open the same page again and again.
    @Test func aPageOpensOnce() async {
        dive.voice.began = Date()
        dive.voice.onEnd?("Fastdive, go to github.com and please open a new tab and go to velofy.co and tell me which one is faster.")
        #expect(await soon { mac.requests.count == 1 })
        await calm()
        #expect(mac.steps == ["Open github.com", "Open velofy.co"])
    }

    /// All the words come before the first silence, so Claude is asked first and the steps run then.
    @Test func afterAGuessTooItOpensOnce() async {
        let text = "Fastdive, open Safari and go to velofy.co and look for the price."
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive, open Safari")
        dive.voice.onPause?(text)
        #expect(await soon { mac.requests.count == 1 })
        dive.voice.onEnd?(text)
        await calm()
        mac.calls("act", #"{"steps":[{"do":"open_url","text":"https://velofy.co"},{"do":"scroll","amount":5}]}"#)
        #expect(await soon { mac.steps.count == 3 })
        await calm()
        #expect(mac.steps.filter { $0 == "Open velofy.co" }.count == 1)
    }

    /// What was for somebody else in the room is not answered, whatever opened for it.
    @Test func itNeverSaysAside() async {
        dive.voice.began = Date()
        dive.voice.onEnd?("Fastdive, write hello")
        #expect(await soon { mac.requests.count == 1 })
        mac.ends("Wrote it.")
        await calm()
        let text = "Open Safari and go to velofy.co and look what Mira wrote there"
        dive.voice.began = Date()
        dive.voice.onWords?("Open Safari")
        dive.voice.onPause?(text)
        #expect(await soon { mac.requests.count == 2 })
        dive.voice.onEnd?(text)
        await calm()
        #expect(mac.requests.last?.contains("aside") == true)
        mac.ends("aside")
        await calm()
        #expect(dive.words != "aside")
    }

    /// They go on while the Mac is still opening the page.
    @Test func goingOnOpensNothingTwice() async {
        mac.slow = true
        say("Fastdive, go to velofy.co", "Fastdive, go to velofy.co and look", "Fastdive, go to velofy.co and look for the price")
        #expect(await soon { mac.steps.count == 1 })
        dive.voice.onEnd?("Fastdive, go to velofy.co and look for the price")
        await calm()
        dive.voice.began = Date()
        dive.voice.onWords?("of the Pro plan")
        mac.slow = false
        mac.go()
        await calm()
        dive.voice.onEnd?("of the Pro plan")
        #expect(await soon { mac.requests.count == 1 })
        await calm()
        #expect(mac.steps == ["Open velofy.co"])
    }

    /// Escape, and later somebody on the phone asks for something. What was in front then is not for them.
    @Test func nobodyElseGetsAnOldPicture() async {
        final class Phone: Caller {
            func says(_ text: String) {}
            func asks(_ question: String, _ detail: String, grave: Bool) {}
            func ends(_ text: String) {}
        }
        (mac.screen["app"], mac.screen["window"], mac.screen["bundle"]) = ("Mail", "Salary letter", "com.apple.mail")
        dive.voice.began = Date()
        dive.voice.onWords?("Fastdive, open Safari")
        await calm()
        dive.watch.onEscape?()
        await calm()
        (mac.screen["app"], mac.screen["window"], mac.screen["bundle"]) = ("Safari", "Velofy", "com.apple.Safari")
        let phone = Phone()
        #expect(dive.take("go to github.com and summarize this page", from: phone) == nil)
        #expect(await soon { mac.requests.count == 1 })
        #expect(mac.requests.last?.contains("Salary letter") == false)
    }

    @Test func aFileIsNoPage() async {
        say("Fastdive, open config.yaml", "Fastdive, open config.yaml and tell")
        await calm()
        #expect(mac.steps.isEmpty)
    }
}
