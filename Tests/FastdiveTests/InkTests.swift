import AppKit
@testable import Fastdive
import FastdiveKit
import SwiftUI
import Testing

/// One after the other, so that others get the main thread in between.
@MainActor
@Suite(.serialized) struct InkTests {
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)

    private func draw(_ json: String) throws -> Command { try JSONDecoder().decode(Command.self, from: Data(#"{"do":"draw",\#(json)}"#.utf8)) }

    private func pen(_ items: String..., still: Bool = false, ground: Ground? = nil) throws -> Ink {
        let ink = Ink()
        (ink.still, ink.ground) = ({ still }, ground)
        for item in items { ink.add(try draw(item), on: screen) }
        return ink
    }

    private static let ring = #""lines":[[200,200,260,190,320,220,300,280,220,290,190,240,205,195]],"x":190,"y":190,"w":130,"h":100"#

    /// A picture of a screen. It is made off the main thread, which the tests of the voice need in time.
    private nonisolated func page(back: CGFloat = 1, _ words: [(String, CGPoint)] = [], spots: [CGRect] = []) async throws -> Ground {
        let c = try #require(CGContext(data: nil, width: 1000, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        c.setFillColor(gray: back, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 1000, height: 700))
        for (i, r) in spots.enumerated() {
            c.setFillColor(gray: i % 2 == 0 ? 0.1 : 0.8, alpha: 1)
            c.fill(r)
        }
        for (text, at) in words {
            c.textPosition = CGPoint(x: at.x, y: 700 - at.y - 14)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(white: 1 - back, alpha: 1)])), c)
        }
        return try #require(c.makeImage().flatMap { Ground($0, width: 1000) })
    }

    // MARK: The pen

    @Test func aLineIsWholeAndThinAtItsEnds() throws {
        let stroke = try #require(try pen(Self.ring).drawings.first?.strokes.first)
        guard case .line(let ink, let edge) = stroke.shape else { Issue.record("no line"); return }
        #expect(stroke.way.dropFirst(3).dropLast(3).allSatisfy { ink.contains($0) && edge.contains($0) })
        let most = try #require(stroke.wide.max())
        #expect(stroke.wide.first! < most * 0.75 && stroke.wide.last! < most * 0.6 && most < 4)
    }

    @Test func theTipIsWhereTheInkIs() throws {
        let ink = try pen(#""text":"Hello you two","x":100,"y":100,"size":30"#)
        let strokes = ink.drawings.flatMap(\.strokes)
        #expect(strokes.count > 12)
        #expect(ink.moving && ink.left > 0.3)
        // In time, and never back.
        #expect(zip(strokes, strokes.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 })
        for stroke in strokes {
            let time = (stroke.start + stroke.end) / 2, tip = try #require(ink.tip(at: time))
            let done = Stroke.outline(stroke.way, stroke.wide, .pen, part: stroke.part(at: time)).boundingRect.insetBy(dx: -9, dy: -9)
            #expect(done.contains(tip))
        }
        #expect(ink.tip(at: strokes.last!.end + 1) == nil)
    }

    @Test func longTextsGoFaster() throws {
        let short = try pen(#""text":"Hello there","x":50,"y":50"#), long = try pen("\"text\":\"\(String(repeating: "words and more ", count: 24))\",\"x\":50,\"y\":50")
        let (a, b) = (short.drawings.last!.end - short.drawings[0].start, long.drawings.last!.end - long.drawings[0].start)
        #expect(a > 0.2 && a < 1.5)
        #expect(b > a && b < 6, "\(b) seconds for 360 letters")
    }

    @Test func withLessMotionAllIsThereAtOnce() throws {
        let ink = try pen(Self.ring, #""text":"Hello","x":50,"y":50"#, still: true)
        #expect(!ink.moving && ink.left < 0.01 && ink.tip(at: Date.timeIntervalSinceReferenceDate + 0.01) == nil)
        #expect(ink.drawings.allSatisfy { $0.end <= Date.timeIntervalSinceReferenceDate })
    }

    @Test func itStopsAndWipes() throws {
        let ink = try pen(Self.ring, "\"text\":\"\(String(repeating: "a long text ", count: 30))\",\"x\":50,\"y\":350")
        #expect(ink.cross(near: CGPoint(x: 200, y: 200)) != nil && ink.cross(near: CGPoint(x: 900, y: 600)) == nil)
        #expect(ink.left > 1)
        // What it has not begun is never drawn.
        ink.stop()
        #expect(ink.left < 1 && ink.drawings.flatMap(\.strokes).allSatisfy { $0.start <= Date.timeIntervalSinceReferenceDate })
        ink.add(try draw(Self.ring), on: screen)
        ink.wipe()
        #expect(ink.isEmpty && !ink.moving && ink.tip(at: .infinity) == nil)
    }

    @Test func theMascotStandsBesideWhatItShows() throws {
        let ink = try pen(Self.ring + #","points":true,"text":"Click here","side":"below""#)
        let place = try #require(ink.target)
        #expect(place.x > 250 && place.y < 260)
        ink.wipe(points: true)
        #expect(ink.isEmpty && ink.target == nil)
    }

    // MARK: Places

    @Test func notesDoNotLieOnEachOther() throws {
        let note = #","text":"one more note","side":"right""#
        let ink = try pen(Self.ring + note, Self.ring + note, Self.ring + note, Self.ring + note)
        let notes = ink.drawings.filter { $0.size > 0 }.map { $0.bounds.insetBy(dx: 9, dy: 9) }
        #expect(notes.count == 4)
        for (i, a) in notes.enumerated() { #expect(!notes[(i + 1)...].contains { $0.intersects(a) }) }
        #expect(notes.allSatisfy { screen.contains($0) })
    }

    @Test func aLineEndsWhereItsWordsEnd() async throws {
        let ground = try await page([("The rent is due on the 5th.", CGPoint(x: 60, y: 200))])
        let row = CGRect(x: 40, y: 196, width: 900, height: 26), words = ground.snug(row, grow: false)
        #expect(words.minX > 58 && words.width > 150 && words.width < 220)
        // Corners that cut a word get all of it, but not the next one.
        let part = ground.snug(CGRect(x: words.maxX - 22, y: 198, width: 14, height: 22), grow: true)
        #expect(abs(part.maxX - words.maxX) < 1.5 && part.width > 20 && part.width < 60)
        let ink = try pen(#""lines":[[37,226,500,226,943,226]],"of":[40,196,900,26],"fit":"text","x":37,"y":226,"w":906,"h":1"#, ground: ground)
        let box = ink.drawings[0].strokes[0].way.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        #expect(abs(box.maxX - words.maxX) < 8 && box.minY > words.maxY - 1)
    }

    @Test func inkCanBeReadOnLightAndOnDark() async throws {
        let item = #""text":"Hello","x":300,"y":300,"color":"white""#
        let day = try pen(item, ground: await page()), night = try pen(item, ground: await page(back: 0))
        #expect(day.drawings[0].color.ink != night.drawings[0].color.ink)
        #expect(day.drawings.count == 1, "clear ground needs no card")
    }

    @Test func aTextMovesOffOtherWords() async throws {
        let row = "All of these words are here to be read and not to be hidden under a note"
        let ground = try await page((0..<4).map { (row + " \($0)", CGPoint(x: 60, y: 200 + 24 * CGFloat($0))) })
        let box = try pen(#""text":"What about this?","x":100,"y":250"#, ground: ground).drawings.first { $0.size > 0 }!.bounds.insetBy(dx: 10, dy: 10)
        #expect(ground.busy(box) < 0.05)
    }

    @Test func wordsOverAPictureLieOnACard() async throws {
        var random = Wobble(seed: 3)
        let ground = try await page(spots: (0..<2500).map { _ in CGRect(x: 500 + 500 * random.next(), y: 350 + 350 * random.next(), width: 14, height: 12) })
        let ink = try pen(#""text":"This can be read on anything","x":300,"y":300"#, ground: ground)
        guard case .paper(let card)? = ink.drawings.first?.strokes.first?.shape else { Issue.record("no card"); return }
        #expect(ink.drawings.dropFirst().allSatisfy { card.boundingRect.contains($0.bounds.insetBy(dx: 10, dy: 10)) })
    }
}

/// One after the other, because fonts that load in all threads at once wait for each other.
@Suite(.serialized) struct HandwritingTests {
    @Test func neighboursNeverLookTheSame() {
        for word in ["aa", "ee", "ll", "oo", "ss", "tt", "00"] {
            let marks = Handwriting(word, size: 60, width: 500).lines[0].compactMap { if case .line(let t) = $0 { t.way } else { nil } }
            // Each from its own corner, so that only the shape counts.
            func shape(_ ways: [[CGPoint]]) -> [CGPoint] {
                let all = ways.joined(), (x, y) = (all.map(\.x).min()!, all.map(\.y).min()!)
                return all.map { CGPoint(x: $0.x - x, y: $0.y - y) }
            }
            let (a, b) = (shape(Array(marks[..<(marks.count / 2)])), shape(Array(marks[(marks.count / 2)...])))
            let away = a.map { p in b.map { hypot($0.x - p.x, $0.y - p.y) }.min()! }.max()!
            #expect(away > 0.7, "\(word)")
        }
    }

    @Test(arguments: ["किराया हर महीने", "আমার সোনার", "வணக்கம்", "ਸਤ ਸ੍ਰੀ", "Привет, мир", "Καλημέρα", "你好世界", "こんにちは", "안녕하세요", "สวัสดี", "مرحبا", "שלום"])
    func everyScriptIsWrittenAsAWhole(_ text: String) {
        let words = Handwriting(text, size: 40, width: 900)
        #expect(words.lines.count == 1 && words.size.width > 40)
        let marks = words.lines[0]
        #expect(marks.count >= text.filter { !$0.isWhitespace && $0 != "," }.count, "each letter has a stroke at least")
        let written = marks.filter { if case .line = $0 { true } else { false } }
        #expect(written.count == marks.count, "by strokes, and not as printed letters")
        #expect(words.backwards == ["مرحبا", "שלום"].contains(text))
    }

    @Test(arguments: [("हिंदी", 1), ("हिदी", 0), ("नहीं", 1), ("ढ़", 1), ("شقيق", 9), ("বাংলা", 0), ("がき", 0), ("ї", 2)])
    func noDotIsLostOrAdded(_ text: String, _ count: Int) {
        let marks = Handwriting(text, size: 40, width: 900).lines[0]
        let dots = marks.filter { if case .line(let t) = $0 { t.way.allSatisfy { hypot($0.x - t.way[0].x, $0.y - t.way[0].y) < 2.5 } } else { false } }
        #expect(dots.count == count)
    }

    @Test func linesFitTheirWidth() {
        let words = Handwriting("a note that is much too long for one line", size: 24, width: 200, balanced: true)
        #expect(words.lines.count > 1 && words.widths.allSatisfy { $0 <= 200 })
        #expect(words.widths.min()! > words.widths.max()! * 0.6, "no line with one lonely word")
        #expect(Handwriting("", size: 24, width: 200).lines.joined().isEmpty)
        #expect(Handwriting("🙂", size: 24, width: 200).lines.joined().isEmpty)
    }
}
