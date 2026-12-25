import AppKit
import CoreText
import SwiftUI

/// Words in handwriting, laid out from 0, 0. Latin letters come from `Hand`, stroke by stroke.
/// Other scripts come from the fonts of macOS, whose letters are right in every combination.
struct Handwriting {
    /// What the pen does for a letter, in order.
    enum Mark {
        case line(Track)
        case letter(Path)

        var start: CGPoint {
            switch self {
            case .line(let trace): trace.way[0]
            case .letter(let path): CGPoint(x: path.boundingRect.minX, y: path.boundingRect.midY)
            }
        }
        var end: CGPoint {
            switch self {
            case .line(let trace): trace.way.last!
            case .letter(let path): CGPoint(x: path.boundingRect.maxX, y: path.boundingRect.midY)
            }
        }
        /// How long it takes the hand, compared with others.
        var long: CGFloat {
            switch self {
            case .line(let trace): trace.long
            case .letter(let path): path.boundingRect.width * 3
            }
        }
    }

    /// Between two strokes the pen is in the air, and quicker.
    static let lift: CGFloat = 0.4

    private(set) var lines: [[Mark]] = []
    /// How wide each line is.
    private(set) var widths: [CGFloat] = []
    private(set) var size = CGSize.zero
    /// How long all of it takes the hand.
    private(set) var long: CGFloat = 0
    /// It goes from right to left.
    private(set) var backwards = false
    let leading: CGFloat

    /// How thick the pen is for letters of this size.
    static func pen(_ em: CGFloat) -> CGFloat { max(min(em, 34) * 0.08 + max(em - 34, 0) * 0.055, 1.35) }

    init(_ text: String, size em: CGFloat, width: CGFloat, balanced: Bool = false) {
        leading = em * 1.18
        // Emoji are pictures and not writing.
        let text = String(text.filter { !($0.unicodeScalars.first?.properties.isEmojiPresentation ?? false) }).precomposedStringWithCanonicalMapping
        var writer = Writer(em: em)
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = part.split(separator: " ").flatMap { writer.word(String($0), room: width) }
            let back = words.lazy.compactMap(\.backwards).first ?? false
            if back { backwards = true }
            var room = width
            if balanced, words.count > 2 {
                // Lines of about the same length look better than a last word alone.
                let least = Self.rows(words, writer.space, width).count
                var (low, high) = (words.map(\.width).max() ?? 0, width)
                while least > 1, high - low > em * 0.2 {
                    let middle = (low + high) / 2
                    if Self.rows(words, writer.space, middle).count > least { low = middle } else { high = middle }
                }
                if least > 1 { room = high }
            }
            for row in Self.rows(words, writer.space, room) {
                let base = em * 0.8 + CGFloat(lines.count) * leading, before = lines.last?.last?.end
                // Each script goes its own way, also in a line of the other kind.
                var (x, places) = (CGFloat(0), [Int: CGFloat]())
                for i in Self.order(row, backwards: back) {
                    places[i] = x
                    x += row[i].width + writer.space
                }
                let marks = row.indices.flatMap { writer.write(row[$0], at: CGPoint(x: places[$0]!, y: base)) }
                long += marks.reduce(0) { $0 + $1.long }
                for (a, b) in zip([before].compactMap { $0 } + marks.map(\.end), marks.map(\.start).dropFirst(before == nil ? 1 : 0)) { long += hypot(b.x - a.x, b.y - a.y) * Self.lift }
                lines.append(marks)
                widths.append(max(x - writer.space, 0))
            }
        }
        size = CGSize(width: widths.max() ?? 0, height: em * 1.05 + CGFloat(max(lines.count, 1) - 1) * leading)
    }

    /// The words of a line from left to right.
    private static func order(_ row: ArraySlice<Writer.Word>, backwards: Bool) -> [Int] {
        var (runs, last) = ([[Int]](), !backwards)
        for i in row.indices {
            // Words without a direction, such as numbers, go with those before them.
            let way = row[i].backwards ?? last
            if way == last, !runs.isEmpty { runs[runs.count - 1].append(i) } else { runs.append([i]) }
            last = way
        }
        let turned = runs.map { row[$0[0]].backwards == true ? $0.reversed() : $0 }
        return (backwards ? turned.reversed() : turned).flatMap { $0 }
    }

    private static func rows(_ words: [Writer.Word], _ space: CGFloat, _ width: CGFloat) -> [ArraySlice<Writer.Word>] {
        var (out, start, x) = ([ArraySlice<Writer.Word>](), 0, CGFloat(0))
        for (i, word) in words.enumerated() {
            if i > start, x + word.width > width {
                out.append(words[start..<i])
                (start, x) = (i, 0)
            }
            x += word.width + space
        }
        return out + [words[start...]]
    }
}

/// Turns words into the ways of the pen.
private struct Writer {
    struct Word {
        /// Strokes with their corners, from the start of the word on the base line, upwards.
        var strokes: [[[CGPoint]]] = []
        /// The same for a font's letters, but downwards and already curved.
        var bones: [[[CGPoint]]] = []
        var glyphs: [Path] = []
        /// How thick its lines are, compared with those of `Hand`.
        var pen: CGFloat = 0.88
        var width: CGFloat
        /// Whether it is read from right to left. Numbers and signs do not say.
        var backwards: Bool?
    }

    let em: CGFloat
    let space: CGFloat
    private let unit: CGFloat
    private var random = Wobble(seed: 0)
    /// How often each letter came already, so that its next form is another one.
    private var times: [Character: Int] = [:]
    /// Strokes of the last letters that hang together.
    private var joined = 0
    private var far: CGFloat = 0

    init(em: CGFloat) {
        self.em = em
        unit = em * Hand.unit
        space = unit * 40
    }

    // MARK: Letters

    /// A letter's forms: each one is a list of strokes, and a stroke is a list of parts between corners.
    private static let forms: [Character: [[[[CGPoint]]]]] = {
        var all: [Character: [[[[CGPoint]]]]] = [:]
        for line in Hand.letters.split(separator: "\n") {
            guard let c = line.first else { continue }
            all[c] = line.dropFirst(2).split(separator: "/").map(strokes)
        }
        for (new, old) in ["’": "'", "‘": "'", "“": "\"", "”": "\"", "‐": "-", "‑": "-", "−": "-", "✔": "✓", "✘": "✗", "′": "'", "″": "\"", "∙": "·", "⋅": "·"] as [Character: Character] { all[new] = all[old] }
        // Small raised digits, for powers.
        for (new, old) in zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ" as String, "0123456789+-n" as String) {
            all[new] = all[old]?.map { $0.map { $0.map { $0.map { CGPoint(x: $0.x * 0.6, y: $0.y * 0.56 + 52) } } } }
        }
        return all
    }()

    private static let marks = Hand.marks.merging(Hand.tails) { $1 }.mapValues { strokes(Substring($0)) }

    private static func strokes(_ text: Substring) -> [[[CGPoint]]] {
        text.split(separator: "|").map { stroke in
            var parts: [[CGPoint]] = []
            for part in stroke.split(separator: ";") {
                let n = part.split(separator: " ").compactMap { Double($0) }
                let points = stride(from: 0, to: n.count - 1, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) }
                parts.append((parts.last?.last.map { [$0] } ?? []) + points)
            }
            return parts
        }
    }

    private static func knows(_ c: Character) -> Bool {
        if forms[c] != nil { return true }
        let parts = Array(String(c).decomposedStringWithCanonicalMapping.unicodeScalars)
        return parts.count > 1 && forms[Character(parts[0])] != nil && parts.dropFirst().allSatisfy { marks[$0] != nil }
    }

    /// The next form of a letter, with its accents on it.
    private mutating func form(_ c: Character) -> [[[CGPoint]]] {
        if let all = Self.forms[c] {
            times[c, default: Int(random.next() + 1)] += 1
            return all[times[c]! % all.count]
        }
        let parts = Array(String(c).decomposedStringWithCanonicalMapping.unicodeScalars)
        let base = parts[0], above = parts.dropFirst().contains { Hand.marks[$0] != nil }
        var out = form(above && base == "i" ? "ı" : above && base == "j" ? "ȷ" : Character(base))
        let all = out.joined().joined(), (left, right) = (all.map(\.x).min() ?? 0, all.map(\.x).max() ?? 0)
        let top = all.map(\.y).max() ?? Hand.small
        // An accent sits over the bowl, and not over the tail that goes to the next letter.
        let middle = base.properties.isLowercase ? min((left + right) / 2, left + 22) : (left + right) / 2
        for mark in parts.dropFirst() {
            let y = Hand.marks[mark] != nil ? top + 6 : 0
            out += (Self.marks[mark] ?? []).map { $0.map { $0.map { CGPoint(x: $0.x + middle, y: $0.y + y) } } }
        }
        return out
    }

    /// A word, or parts of it if it is wider than there is room.
    mutating func word(_ text: String, room: CGFloat) -> [Word] {
        guard text.allSatisfy(Self.knows) else { return printed(text, room: room) }
        random.seed = text.utf8.reduce(random.seed &+ 7) { $0 &* 31 &+ UInt64($1) }
        var word = Word(width: 0, backwards: text.contains(where: \.isLetter) ? false : nil)
        // Where the letters so far end, in each band of their height.
        var edge: [CGFloat]?
        var x: CGFloat = 0
        for c in text {
            let size = 1 + 0.03 * random.next(), turn = 0.022 * random.next()
            let up = 1.1 * random.next() + 1.3 * sin((far + x) / 90)
            // No two letters of a hand are the same.
            var strokes = form(c).map { stroke in
                var last: CGPoint?
                return stroke.map { part in
                    part.enumerated().map { i, p in
                        // A corner stays one place for both of its parts.
                        if i == 0, let last { return last }
                        let q = CGPoint(x: p.x + 1.1 * random.next(), y: p.y + 1.1 * random.next())
                        let new = CGPoint(x: (q.x + q.y * (0.09 - turn)) * size, y: (q.y + q.x * turn) * size + up)
                        last = new
                        return new
                    }
                }
            }
            let sides = Self.sides(strokes, alone: ".,:;'\"’‘“”".contains(c))
            // What hangs under the line may reach below the word before.
            let start = edge.map { Self.place(sides.left, after: $0) } ?? -(sides.left.dropFirst(5).min().flatMap { $0 < 1e5 ? $0 : nil } ?? sides.left.min()!)
            strokes = strokes.map { $0.map { $0.map { CGPoint(x: $0.x + start, y: $0.y) } } }
            edge = zip(sides.right, edge ?? sides.right.map { _ in -1e6 }).map { max($0 + start, $1) }
            x = max(x, start + (strokes.joined().joined().map(\.x).max().map { $0 - start } ?? 0))
            join(&word.strokes, &strokes, c)
            word.strokes += strokes
        }
        far += x + 40
        word.width = x * unit
        word.strokes = word.strokes.map { $0.map { $0.map { CGPoint(x: $0.x * unit, y: $0.y * unit) } } }
        return [word]
    }

    /// Now and then the tail of a letter runs into the next one, as in a quick hand.
    private mutating func join(_ done: inout [[[CGPoint]]], _ next: inout [[[CGPoint]]], _ c: Character) {
        guard let end = done.last?.last?.last, let start = next.first?.first?.first, let part = next.first?.first, part.count > 1 else { return }
        let gap = start.x - end.x, down = c != "e"
        let fits = end.y > 0 && end.y < 13 && gap > 3 && gap < 26 && "eijmnpru".contains(c)
        guard fits, joined < 2, random.next() > -0.35 else { return joined = 0 }
        joined += 1
        var stroke = done.removeLast()
        if down {
            // Up to the top of the next stem, and down again.
            stroke[stroke.count - 1].append(CGPoint(x: start.x - 1, y: start.y - 1))
            stroke += [[CGPoint(x: start.x - 1, y: start.y - 1)] + part.dropFirst()]
        } else {
            stroke[stroke.count - 1] += part
        }
        next[0] = stroke + next[0].dropFirst()
    }

    // MARK: Spacing

    private static let bands = 19

    /// The left and the right edge of a letter in each band of 8 units of its height.
    private static func sides(_ strokes: [[[CGPoint]]], alone: Bool) -> (left: [CGFloat], right: [CGFloat]) {
        var (left, right) = ([CGFloat](repeating: 1e6, count: bands), [CGFloat](repeating: -1e6, count: bands))
        for part in strokes.joined() {
            for p in Nib.curve(part, step: 5) {
                let band = min(max(Int((p.y + 44) / 8), 0), bands - 1)
                (left[band], right[band]) = (min(left[band], p.x), max(right[band], p.x))
            }
        }
        // Nothing stands right over a comma or under a quote, or it would look like a part of it.
        if alone { for i in 5..<12 { (left[i], right[i]) = (min(left[i], left.min()! + 3), max(right[i], right.max()! - 5)) } }
        return (left, right)
    }

    /// Moves a letter so near to the ones before it that the white between them is as wide as always.
    private static func place(_ left: [CGFloat], after right: [CGFloat]) -> CGFloat {
        let (most, least) = (right.max()!, left.min()!)
        // Where one of the two has nothing, the white goes on only a little into it.
        let gaps = zip(left, right).enumerated().compactMap { band, side -> (gap: CGFloat, both: Bool)? in
            let (l, r) = (side.0 < 1e5, side.1 > -1e5)
            guard l || r, band >= 4 else { return nil }
            return ((l ? side.0 : least + 14) - (r ? side.1 : most - 14), l && r)
        }
        func white(_ x: CGFloat) -> CGFloat {
            gaps.reduce(0) { $0 + min($1.gap + x, 44) } / CGFloat(max(gaps.count, 1))
        }
        // Nothing touches, also not by a corner in the next band.
        var near = -CGFloat.infinity
        for i in left.indices where left[i] < 1e5 {
            for j in max(i - 1, 0)...min(i + 1, bands - 1) where right[j] > -1e5 { near = max(near, right[j] - left[i] + (i == j ? 17 : 14)) }
        }
        var (low, high) = (most - least - 60, most - least + 30)
        for _ in 0..<12 {
            let middle = (low + high) / 2
            if white(middle) < 22 { low = middle } else { high = middle }
        }
        return max(high, near)
    }

    // MARK: Other scripts

    /// Letters from a font of macOS.
    private mutating func printed(_ text: String, room: CGFloat) -> [Word] {
        // Bradley Hand has Cyrillic and Greek too. The others come in the usual weight.
        let hand = CTFontCreateWithName("BradleyHandITCTT-Bold" as CFString, em, nil)
        var glyphs = [CGGlyph](repeating: 0, count: text.utf16.count)
        let knows = CTFontGetGlyphsForCharacters(hand, Array(text.utf16), &glyphs, glyphs.count)
        let words = NSAttributedString(string: text, attributes: [.font: knows ? hand : NSFont.systemFont(ofSize: em) as CTFont])
        let setter = CTTypesetterCreateWithAttributedString(words)
        var (out, at) = ([Word](), 0)
        while at < words.length {
            let count = CTTypesetterSuggestLineBreak(setter, at, room)
            let line = CTTypesetterCreateLine(setter, CFRange(location: at, length: count))
            var word = Word(glyphs: shapes(line), width: CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            let back = text.unicodeScalars.contains { (0x590...0x8FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
            word.backwards = back
            // Chinese and Japanese signs have many strokes, and need a finer pen.
            if text.unicodeScalars.contains(where: \.properties.isIdeographic) { word.pen = 0.7 }
            let all = CGMutablePath()
            word.glyphs.forEach { all.addPath($0.cgPath) }
            let strokes = Bones.strokes(all, em: em, backwards: back)
            if !strokes.isEmpty { (word.bones, word.glyphs) = (strokes.map { $0.map { $0.map(sway) } }, []) }
            far += word.width / unit + 40
            out.append(word)
            at += count
        }
        return out
    }

    /// The small differences of a hand, for letters that are all the same.
    private func sway(_ p: CGPoint) -> CGPoint {
        let (x, y) = (far + p.x / unit, p.y / unit)
        return CGPoint(x: p.x + unit * (1.5 * sin(x / 37 + y / 29) + 0.8 * sin(x / 13)), y: p.y + unit * (1.7 * sin(x / 61) + 1.1 * sin(x / 23 + y / 41)))
    }

    private func shapes(_ line: CTLine) -> [Path] {
        (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run in
            let count = CTRunGetGlyphCount(run)
            var (glyphs, places) = ([CGGlyph](repeating: 0, count: count), [CGPoint](repeating: .zero, count: count))
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            return (0..<count).compactMap { i in
                var to = CGAffineTransform(translationX: places[i].x, y: -places[i].y).scaledBy(x: 1, y: -1)
                return CTFontCreatePathForGlyph(font, glyphs[i], &to).flatMap { $0.isEmpty ? nil : Path($0) }
            }
        }
    }

    // MARK: The pen

    /// The marks of a word that starts here.
    func write(_ word: Word, at start: CGPoint) -> [Handwriting.Mark] {
        let pen = Handwriting.pen(em), reach = Hand.small * unit
        let strokes = word.strokes.map { stroke in
            let parts = stroke.map { Nib.curve($0.map { CGPoint(x: start.x + $0.x, y: start.y - $0.y) }, step: max(unit * 3, 0.5)) }
            return Handwriting.Mark.line(Nib.trace(parts, width: pen, reach: reach, step: max(em * 0.045, 0.8), lift: 1.8, thin: 0.5, seed: start.x))
        }
        let bones = word.bones.map { stroke in
            Handwriting.Mark.line(Nib.trace(stroke.map { $0.map { CGPoint(x: start.x + $0.x, y: start.y + $0.y) } }, width: pen * word.pen, reach: reach, step: max(em * 0.045, 0.8), lift: 1.4, thin: 0.6, seed: start.x))
        }
        return strokes + bones + word.glyphs.map { .letter($0.offsetBy(dx: start.x, dy: start.y)) }
    }
}
