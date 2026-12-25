import AppKit
@testable import Fastdive
import FastdiveKit
import Testing

/// Keeping drawings, on a Mac that is only played. The files go to a folder of the test.
@MainActor
@Suite(.serialized)
final class KeepTests {
    private let mac = Trial()
    private let dive: Dive
    private let keep: Keep
    private let folder = FileManager.default.temporaryDirectory.appending(path: "keep-\(UUID())/Fastdive")
    private let board = NSPasteboard.withUniqueName()
    private var opened: [URL] = []
    private var shots = 0
    /// What a click on the small picture does.
    private var clicks: [() -> Void] = []
    /// Seconds since a key was pressed.
    private var typed = 1000.0

    init() {
        dive = Dive(trial: mac)
        (dive.formal, dive.hearsYes, dive.careful, dive.show, dive.always) = (false, true, false, false, true)
        keep = Keep(dive)
        dive.connect()
        keep.folder = folder
        keep.board = board
        keep.open = { [unowned self] in opened.append($0) }
        // The picture is offered after its file is there, and a test may be over by then.
        keep.offer = { [weak self] _, _, open in self?.clicks.append(open) }
        keep.typed = { [unowned self] in typed }
        keep.shoot = { [unowned self] _, _ in
            shots += 1
            let c = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return Shot(image: c.makeImage()!, scale: 2)
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        board.releaseGlobally()
    }

    private func soon(_ seconds: Double = 4, _ so: () -> Bool) async -> Bool {
        let last = Date() + seconds
        while !so() {
            if Date() > last { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private func hear(_ text: String) {
        dive.voice.began = Date()
        dive.voice.onWords?(text)
        dive.voice.onEnd?(text)
    }

    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    /// Claude draws a ring and says this.
    private func draw(_ say: String = "The rent grew most in March.") async {
        let before = mac.requests.count
        hear("Fastdive, explain the chart")
        #expect(await soon { mac.requests.count == before + 1 })
        mac.calls("scribble", #"{"items":[{"kind":"circle","id":1,"text":"March"}],"say":"\#(say)"}"#)
        #expect(await soon { !dive.ink.isEmpty && dive.words == say })
        mac.ends("")
        #expect(await soon { dive.phase != .working || dive.words == say })
    }

    /// Something else happens after the drawing.
    private func talk(_ answer: String) async {
        let before = mac.requests.count
        hear("Fastdive, what is on my screen")
        #expect(await soon { mac.requests.count == before + 1 })
        mac.ends(answer)
        #expect(await soon { dive.words == answer })
    }

    @Test(arguments: ["Fastdive, keep this", "Fastdive, save the drawing", "Fastdive, drawing rakh lo", "keep the drawing", "Fastdive, save it"])
    func itKeepsTheDrawing(_ text: String) async throws {
        await draw()
        hear(text)
        #expect(await soon { files.count == 1 })
        #expect(await soon { dive.words == "Kept it in your Pictures." || dive.words.hasPrefix("Pictures mein") })
        #expect(mac.requests.count == 1 && mac.steps.isEmpty)
        #expect(clicks.count == 1 && opened.isEmpty)
        clicks.first?()
        #expect(opened.map(\.lastPathComponent) == files)
        let file = folder.appending(path: files[0]), source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], png = fields?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        #expect((png?[kCGImagePropertyPNGDescription] as? String) == "The rent grew most in March.\nMarch")
        #expect(((fields?[kCGImagePropertyDPIWidth] as? Double) ?? 0).rounded() == 144)
    }

    @Test(arguments: ["Fastdive, keep this", "Fastdive, save this", "Fastdive, save it", "Fastdive, keep the drawing", "Fastdive, copy the drawing"])
    func withoutADrawingTheWordsAreForClaude(_ text: String) async {
        hear(text)
        #expect(await soon { mac.requests.count == 1 })
        #expect(shots == 0 && files.isEmpty)
    }

    @Test func nothingIsKeptUnasked() async {
        await draw()
        await talk("Notes.")
        dive.wipe()
        #expect(shots == 0 && files.isEmpty)
    }

    @Test func saveItIsForTheDocumentWhenTheDrawingIsOld() async {
        await draw()
        await talk("Notes.")
        hear("Fastdive, save it")
        #expect(await soon { mac.requests.count == 3 })
        #expect(shots == 0)
    }

    @Test func saveItIsForTheDocumentWhenThePersonHasTyped() async {
        await draw()
        typed = 0
        hear("Fastdive, save it")
        #expect(await soon { mac.requests.count == 2 })
        #expect(shots == 0)
    }

    @Test func keepItCanBeAnAnswer() async {
        await draw()
        await talk("Should I delete the old one or keep it?")
        hear("keep it")
        #expect(await soon { mac.requests.count == 3 })
        #expect(shots == 0)
    }

    @Test(arguments: ["keep this", "you can keep this one", "save the date"])
    func talkBetweenPeopleKeepsNothing(_ text: String) async {
        await draw()
        // The two are not talking any more.
        dive.stop()
        #expect(await soon { dive.phase == .idle })
        hear("Fastdive, stop")
        #expect(await soon(8) { dive.phase == .idle })
        dive.formal = true
        hear(text)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(shots == 0 && files.isEmpty)
    }

    @Test func aCopyGoesToTheClipboardAndNowhereElse() async {
        await draw()
        hear("Fastdive, copy the drawing")
        #expect(await soon { board.data(forType: .png) != nil })
        #expect(files.isEmpty && clicks.isEmpty)
        // What was said is not in it, because nobody sees that it is there.
        let source = board.data(forType: .png).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
        let fields = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        #expect((fields?[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGDescription] == nil)
    }

    @Test func otherAnswersAreNotInThePicture() async {
        await draw()
        await talk("Your bank wrote about the loan.")
        #expect(keep.words == "The rent grew most in March.\nMarch")
        dive.wipe()
        #expect(keep.words.isEmpty)
        await draw("This one is new.")
        #expect(keep.words == "This one is new.\nMarch")
    }

    @Test func itShowsWhatWasKept() async {
        hear("Fastdive, show me what I kept")
        #expect(await soon { dive.words.hasPrefix("Nothing yet.") })
        #expect(opened.isEmpty)
        await draw()
        hear("Fastdive, keep this")
        #expect(await soon { files.count == 1 })
        #expect(await soon { dive.words == "Kept it in your Pictures." })
        hear("Fastdive, show me what I kept")
        #expect(await soon { opened == [folder] })
        #expect(mac.requests.count == 1)
    }

    @Test func theMenuKeepsToo() async {
        let menu = NSMenu()
        keep.add(to: menu)
        #expect(menu.items.isEmpty)
        await draw()
        keep.add(to: menu)
        #expect(menu.items.map(\.title) == ["Keep the Drawing"])
        dive.ink.onKeep?()
        #expect(await soon { files.count == 1 })
        #expect(mac.requests.count == 1)
    }

    @Test func aPictureThatFailsIsTold() async {
        await draw()
        keep.shoot = { _, _ in nil }
        hear("Fastdive, keep this")
        #expect(await soon { dive.words.hasPrefix("I couldn’t take the picture.") })
        #expect(files.isEmpty)
    }
}
