import AppKit
import FastdiveKit
import SwiftUI

/// One movement of the pen: a line of a shape or of a letter.
struct Stroke {
    enum Shape {
        /// The edge around a line keeps it readable on anything.
        case line(ink: Path, edge: Path)
        /// A letter of a font, for the few that cannot be written stroke by stroke.
        case letter(Path)
        /// Something soft that lies behind words.
        case paper(Path)
    }
    enum Tip { case pen, dashed, marker }

    let shape: Shape
    /// Where the tip goes, in even steps of time, and half of the ink's width there.
    let way: [CGPoint]
    var wide: [CGFloat] = []
    var tip = Tip.pen
    let start, end: TimeInterval

    init(_ shape: Shape, way: [CGPoint], start: TimeInterval, end: TimeInterval) { (self.shape, self.way, self.start, self.end) = (shape, way, start, end) }

    init(_ trace: Track, tip: Tip, edge: CGFloat, start: TimeInterval, end: TimeInterval) {
        (way, wide, self.tip, self.start, self.end) = (trace.way, trace.wide, tip, start, end)
        shape = .line(ink: Self.outline(way, wide, tip), edge: tip == .marker ? Path() : Self.outline(way, wide, tip, more: edge))
    }

    static func outline(_ way: [CGPoint], _ wide: [CGFloat], _ tip: Tip, part: Double = 1, more: CGFloat = 0) -> Path {
        switch tip {
        case .pen: Nib.outline(way, wide, part: part, more: more)
        case .dashed: Nib.dashes(way, wide, part: part, more: more)
        case .marker: Nib.swipe(way, wide, part: part)
        }
    }

    /// How far the pen is, from 0 to 1.
    func part(at time: TimeInterval) -> Double {
        end > start ? min(max((time - start) / (end - start), 0), 1) : time >= start ? 1 : 0
    }

    func tip(at time: TimeInterval) -> CGPoint {
        let at = part(at: time) * Double(way.count - 1)
        return Nib.mix(way[Int(at)], way[min(Int(at) + 1, way.count - 1)], at - at.rounded(.down))
    }
}

/// What the pen draws without a new thought: a shape, or one line of words.
struct Drawing: Identifiable {
    struct Color: Equatable {
        let ink, edge: SwiftUI.Color
        /// How wide the edge is. Between light and dark it has more to do.
        var rim: CGFloat = 1.6
    }

    var id: Int
    let color: Color
    /// The size of its letters. A shape has none.
    var size: CGFloat = 0
    /// It only points at something, and goes when that is done.
    let points: Bool
    var strokes: [Stroke]
    let bounds: CGRect

    var start: TimeInterval { strokes.first?.start ?? 0 }
    var end: TimeInterval { strokes.last?.end ?? 0 }

    func isNear(_ p: CGPoint) -> Bool {
        guard bounds.contains(p) else { return false }
        return size > 0 || strokes.contains { $0.way.contains { hypot($0.x - p.x, $0.y - p.y) < 24 } }
    }

    /// Draws as much as there is at `time`: the ink, or what lies under all ink.
    func draw(in c: GraphicsContext, at time: TimeInterval, edge: Bool) {
        var all = Path()
        for stroke in strokes {
            let part = stroke.part(at: time)
            guard part > 0 else { break }
            switch stroke.shape {
            case .paper(let sheet):
                guard edge else { continue }
                var c = c
                c.opacity = part
                c.addFilter(.shadow(color: .black.opacity(0.22), radius: 7, y: 2.5))
                c.fill(sheet, with: .color(color.edge.opacity(0.97)))
                c.stroke(sheet, with: .color(color.ink.opacity(0.13)), lineWidth: 1)
            case .line(let ink, let rim):
                if stroke.tip == .marker {
                    // The words shine through, so it lies under the ink of the others.
                    if edge { c.fill(part < 1 ? Stroke.outline(stroke.way, stroke.wide, .marker, part: part) : ink, with: .color(color.ink)) }
                } else {
                    all.addPath(part < 1 ? Stroke.outline(stroke.way, stroke.wide, stroke.tip, part: part, more: edge ? color.rim : 0) : edge ? rim : ink)
                }
            case .letter(let letter):
                all.addPath(edge ? letter.strokedPath(StrokeStyle(lineWidth: color.rim * 2, lineCap: .round, lineJoin: .round)) : part < 1 ? Self.front(of: letter, at: stroke.tip(at: time).x) : letter)
            }
        }
        guard !all.isEmpty else { return }
        if edge {
            c.fill(all, with: .color(color.edge.opacity(0.88)))
        } else {
            c.drawLayer { c in
                c.fill(all, with: .color(color.ink))
                // Ink is never quite even.
                c.blendMode = .sourceAtop
                c.fill(Path(all.boundingRect.insetBy(dx: -2, dy: -2)), with: .tiledImage(Grain.image, scale: 0.5))
            }
        }
    }

    /// The part of a letter up to x. The front leans like the writing.
    private static func front(of letter: Path, at x: CGFloat) -> Path {
        let b = letter.boundingRect.insetBy(dx: -6, dy: -6)
        return letter.intersection(Path { p in
            p.addLines([CGPoint(x: b.minX, y: b.minY), CGPoint(x: x + b.height * 0.12, y: b.minY), CGPoint(x: x - b.height * 0.12, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)])
        })
    }
}

/// The small lights and darks in ink that has dried on paper.
private enum Grain {
    static let image: Image = {
        let side = 128
        var random = Wobble(seed: 11)
        // Coarse spots that fit together at the sides, and fine ones on top.
        let spots = (0..<256).map { _ in random.next() }
        func coarse(_ x: Int, _ y: Int, _ step: Int) -> CGFloat {
            let (i, j, n) = (x / step, y / step, side / step)
            let (u, v) = (CGFloat(x % step) / CGFloat(step), CGFloat(y % step) / CGFloat(step))
            func at(_ i: Int, _ j: Int) -> CGFloat { spots[((i % n) * 31 + (j % n) * 17 + step) % 256] }
            return (at(i, j) * (1 - u) + at(i + 1, j) * u) * (1 - v) + (at(i, j + 1) * (1 - u) + at(i + 1, j + 1) * u) * v
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let v = 0.55 * coarse(x, y, 16) + 0.35 * coarse(x, y, 4) + 0.4 * random.next(), i = (y * side + x) * 4
                let much = min(abs(v), 1) * (v > 0 ? 0.26 : 0.17)
                pixels[i + 3] = UInt8(much * 255)
                if v > 0 { for k in 0..<3 { pixels[i + k] = UInt8(much * 255) } }
            }
        }
        let c = pixels.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage() }
        return Image(decorative: c!, scale: 1)
    }()
}

/// Small numbers from -1 to 1 that are the same each time.
struct Wobble {
    var seed: UInt64

    mutating func next() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 40 % 2001) / 1000 - 1
    }
}

/// Everything that Fastdive has drawn on the screen, and the pen that draws it.
@MainActor
@Observable
final class Ink {
    private(set) var drawings: [Drawing] = [] { didSet { ties.keep(drawings); onChange?() } }
    /// Keeps the drawings on what they point at.
    let ties = Ties()
    /// The pen is at work.
    private(set) var moving = false
    /// The display with the drawings, in the coordinates of events. All places here count from its corner.
    var display: CGRect { ties.display }
    @ObservationIgnored var onChange: (() -> Void)?
    /// Keeps them as a picture, and the sheet that they are on.
    @ObservationIgnored var onKeep: (() -> Void)?
    @ObservationIgnored weak var paper: NSWindow?
    /// What the pen draws now and next.
    @ObservationIgnored private var queue: [Stroke] = []
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var resting: Task<Void, Never>?

    private static var now: TimeInterval { Date.timeIntervalSinceReferenceDate }
    var isEmpty: Bool { drawings.isEmpty }
    /// Seconds until the pen is done.
    var left: Double { max((drawings.last?.end ?? 0) - Self.now, 0) }

    private static let dark = Color(cgColor: Arrow.ink)
    /// The warm white of paper, for the edges and sheets on light ground.
    private static let sheet = Color(red: 0.995, green: 0.99, blue: 0.98)
    /// Each ink for light and for dark ground: deep on paper, and like chalk on a board.
    private static let inks: [String: (day: Color, night: Color)] = [
        "red": (Color(red: 0.80, green: 0.17, blue: 0.13), Color(red: 1, green: 0.47, blue: 0.39)),
        "orange": (Color(red: 0.83, green: 0.37, blue: 0.05), Color(red: 1, green: 0.64, blue: 0.33)),
        "yellow": (Color(red: 0.80, green: 0.54, blue: 0.02), Color(red: 1, green: 0.84, blue: 0.40)),
        "green": (Color(red: 0.06, green: 0.45, blue: 0.29), Color(red: 0.46, green: 0.85, blue: 0.59)),
        "blue": (Color(red: 0.12, green: 0.31, blue: 0.70), Color(red: 0.51, green: 0.74, blue: 1)),
        "pink": (Color(red: 0.76, green: 0.16, blue: 0.42), Color(red: 1, green: 0.57, blue: 0.74)),
        // The two that cannot be seen on their own ground change places there.
        "white": (Color(red: 0.13, green: 0.14, blue: 0.19), Color(red: 0.98, green: 0.975, blue: 0.96)),
        "black": (Color(red: 0.13, green: 0.14, blue: 0.19), Color(red: 0.98, green: 0.975, blue: 0.96)),
    ]
    /// What the drawings lie on. Without it, the ink is for light ground, with a strong edge.
    @ObservationIgnored var ground: Ground?
    /// The person wants things to move less, so everything is there at once.
    @ObservationIgnored var still: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The ink that can be read where the light is `light`.
    private static func color(_ name: String?, on light: CGFloat?) -> Drawing.Color {
        let ink = inks[name ?? ""] ?? inks["red"]!
        let between = light.map { 1 - min(abs($0 - 0.5) * 2.8, 1) } ?? 0.8
        let night = switch name {
        case "white": light ?? 0 < 0.82
        case "yellow": light ?? 1 < 0.75
        case "black": light ?? 1 < 0.18
        default: light ?? 1 < 0.44
        }
        return .init(ink: night ? ink.night : ink.day, edge: night ? dark : sheet, rim: 0.7 + 1.5 * between)
    }

    // MARK: Drawing

    /// Puts one item of the engine at the end of the pen's queue.
    func add(_ c: Command, on display: CGRect) {
        // There is one sheet, and it is on the display that is worked on.
        if display != self.display { (drawings, queue) = ([], []) }
        ties.display = display
        let still = still()
        // Claude thinks faster than a hand writes, so the pen hurries when much is waiting for it.
        var pen = Pen(time: still ? Self.now : max(Self.now + 0.1, drawings.last?.end ?? 0), place: drawings.last?.strokes.last?.way.last, hurry: still ? .infinity : min(1 + left, 4))
        let points = c.points ?? false
        var new: [Drawing] = []

        var ways = (c.lines ?? []).map { line in stride(from: 0, to: line.count - 1, by: 2).map { CGPoint(x: line[$0], y: line[$0 + 1]) } }.filter { $0.count > 1 }
        var area = CGRect(x: c.x ?? 0, y: c.y ?? 0, width: c.w ?? 0, height: c.h ?? 0)
        fit(&ways, &area, c)
        clear(&ways, &area, c)
        if !ways.isEmpty {
            let all = Array(ways.joined()), light = ground.map { $0.light(all) }
            let marker = c.pen == "marker", tip = marker ? Stroke.Tip.marker : .pen
            var color = Self.color(c.color, on: light)
            if marker { color = Self.marker(c.color, night: (ground?.light(area) ?? 1) < 0.5) }
            let width = marker ? min(max(area.height / CGFloat(ways.count) + 6, 15), 60) : Self.width
            // The head of an arrow is whole, also when its line is not.
            let strokes = ways.enumerated().map { pen.line($1, width: width, tip: $0 == 0 && c.pen == "dashed" ? .dashed : tip, edge: color.rim) }
            let box = all.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            new.append(Drawing(id: count, color: color, points: points, strokes: strokes, bounds: box.insetBy(dx: -14, dy: marker ? -width : -14)))
        }
        if let badge = c.badge, !badge.isEmpty {
            let ring = new.first?.bounds ?? area, em: CGFloat = badge.count > 1 ? 17 : 21, words = Handwriting(badge, size: em, width: .infinity)
            let start = CGPoint(x: ring.midX - words.size.width / 2 - em * 0.03, y: ring.midY - em * 0.46)
            new += write(words, at: start, em: em, letters: badge.count, color: new.first?.color ?? Self.color(c.color, on: nil), points: points, pen: &pen) { _ in 0 }
        }
        if let text = c.text, !text.isEmpty {
            var em = c.size ?? 28
            let room = CGRect(origin: .zero, size: display.size).insetBy(dx: 12, dy: 10)
            let beside = c.side.flatMap { $0.isEmpty ? nil : $0 }
            let keep = (c.keep ?? []).filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
            let wide = beside == "in" ? max(area.width - 18, 40) : beside != nil ? min(max(em * 11, 200), room.width) : min(area.width > 60 ? area.width : .infinity, max(room.maxX - area.minX, 200))
            var words = Handwriting(text, size: em, width: wide, balanced: beside != nil)
            // A card holds its words.
            while beside == "in", em > 14, words.size.height > area.height - 6 {
                em *= 0.9
                words = Handwriting(text, size: em, width: wide, balanced: true)
            }
            let place = beside.map { spot(for: words.size, beside: area, first: $0, in: room, keep: keep) } ?? free(CGRect(origin: area.origin, size: words.size), in: room)
            let x = max(min(place.x, room.maxX - words.size.width), room.minX), y = max(min(place.y, room.maxY - words.size.height), room.minY)
            let box = CGRect(x: x, y: y, width: words.size.width, height: words.size.height), light = ground.map { $0.light(box) }
            var color = Self.color(c.color, on: light)
            // A note has the ink of its shape, if that can be read there too.
            if let shape = new.first?.color, c.pen != "marker", let light, abs(light - 0.5) < 0.3 { color = .init(ink: shape.ink, edge: shape.edge, rim: color.rim) }
            // Words on top of other things are hard to read, and the more so the longer they are.
            if let ground, let light, beside != "in", ground.busy(box) > (text.count > 24 ? 0.035 : 0.08) {
                let plain = Self.color(c.color, on: light < 0.5 ? 0 : 1)
                color = .init(ink: plain.ink, edge: plain.edge, rim: 0)
                let sheet = box.insetBy(dx: -em * 0.5, dy: -em * 0.3).offsetBy(dx: 0, dy: em * 0.04)
                new.append(Drawing(id: count + new.count, color: color, size: em, points: points, strokes: [pen.paper(sheet)], bounds: sheet.insetBy(dx: -18, dy: -18)))
            }
            // Under, over and in a shape, each line is in the middle, and at its left they end beside it.
            let middle = ["below", "above", "in"].contains(beside) ? 0.5 : beside == "left" || words.backwards ? 1.0 : 0
            new += write(words, at: CGPoint(x: x, y: y), em: em, letters: text.count, color: color, points: points, pen: &pen) { (words.size.width - $0) * middle }
        }
        guard !new.isEmpty else { return }
        for i in new.indices { new[i].id = count + i }
        count += new.count
        if !still {
            queue += new.flatMap(\.strokes)
            moving = true
        }
        drawings += new
        ties.add(c, new, on: display)
        rest()
    }

    /// How thick the lines of shapes are.
    private static let width: CGFloat = 3.5

    /// A marker lets the words shine through.
    private static func marker(_ name: String?, night: Bool) -> Drawing.Color {
        let ink = inks[name ?? "yellow"] ?? inks["yellow"]!
        let bright = name == nil || name == "yellow" ? Color(red: 1, green: 0.82, blue: 0.10) : ink.night
        return .init(ink: bright.opacity(night ? 0.32 : 0.40), edge: .clear, rim: 0)
    }

    /// The lines of some words, one drawing for each.
    private func write(_ words: Handwriting, at start: CGPoint, em: CGFloat, letters: Int, color: Drawing.Color, points: Bool, pen: inout Pen, indent: (CGFloat) -> CGFloat) -> [Drawing] {
        // A long text goes faster, so that nobody has to wait for it.
        pen.pace(words, letters: letters, em: em)
        return zip(words.lines, words.widths).compactMap { line, width in
            let left = CGPoint(x: start.x + indent(width), y: start.y)
            let strokes = line.map { pen.mark($0, from: left, edge: color.rim) }
            guard !strokes.isEmpty else { return nil }
            let box = strokes.reduce(CGRect.null) { all, stroke in
                switch stroke.shape {
                case .line(let ink, _), .letter(let ink), .paper(let ink): all.union(ink.boundingRect)
                }
            }
            return Drawing(id: 0, color: color, size: em, points: points, strokes: strokes, bounds: box.insetBy(dx: -8, dy: -8))
        }
    }

    // MARK: Places

    /// Moves a shape to what is really there: words are often shorter than their control, and
    /// Claude's corners may cut through them.
    private func fit(_ ways: inout [[CGPoint]], _ area: inout CGRect, _ c: Command) {
        guard let ground, let o = c.of, o.count == 4, let fit = c.fit, !ways.isEmpty else { return }
        let of = CGRect(x: o[0], y: o[1], width: o[2], height: o[3])
        var to = ground.snug(of, grow: ["words", "round", "frame"].contains(fit))
        // A ring and a box need some air around the words.
        if to != of, fit == "round" { to = to.insetBy(dx: -min(to.width * 0.06, 9) - 3, dy: -to.height * 0.12 - 2) }
        if to != of, fit == "frame" { to = to.insetBy(dx: -7, dy: -6) }
        // Around a control, only what is far too wide gets narrower. A button's words are not the button.
        if fit == "wide" { to = of.width > 200 && to.width < of.width * 0.6 ? CGRect(x: to.minX, y: of.minY, width: to.width, height: of.height) : of }
        guard to != of || fit == "aim" else { return }
        if fit == "aim" {
            guard let a = ways[0].first, let b = ways[0].last else { return }
            // The arrow turns to the words, and gets as long as it needs to be. If there is a ring
            // around them already, it ends there.
            let ring = drawings.last { $0.size == 0 && $0.strokes.count == 1 && $0.strokes[0].tip == .pen && ties.bounds(of: $0).contains(to) && !ties.bounds(of: $0).contains(a) }
            guard ring != nil || to.width < of.width * 0.8 else { return }
            let near = ring?.strokes[0].way.min { hypot($0.x - a.x, $0.y - a.y) < hypot($1.x - a.x, $1.y - a.y) } ?? CGPoint(x: min(max(a.x, to.minX), to.maxX), y: min(max(a.y, to.minY), to.maxY))
            let far = hypot(a.x - near.x, a.y - near.y)
            guard far > 30, hypot(b.x - a.x, b.y - a.y) > 10 else { return }
            let end = Nib.mix(near, a, 8 / far), (u, v) = (CGPoint(x: b.x - a.x, y: b.y - a.y), CGPoint(x: end.x - a.x, y: end.y - a.y))
            let size = u.x * u.x + u.y * u.y, (r, i) = ((v.x * u.x + v.y * u.y) / size, (v.y * u.x - v.x * u.y) / size)
            guard hypot(r, i) > 0.3, hypot(r, i) < 2.5 else { return }
            ways = ways.enumerated().map { k, way in
                // The head keeps its size.
                let grown = k == 0 ? 1 : max(hypot(r, i), 0.001), from = k == 0 ? a : b, to = k == 0 ? a : end
                return way.map { p in
                    let q = CGPoint(x: p.x - from.x, y: p.y - from.y)
                    return CGPoint(x: to.x + (q.x * r - q.y * i) / grown, y: to.y + (q.x * i + q.y * r) / grown)
                }
            }
            return
        }
        if fit == "mark" {
            // It keeps its shape, and stands before the first line of the words or after it.
            let x = ways[0][0].x < of.midX ? to.minX - of.minX : to.maxX - of.maxX, y = to.minY + min(to.height / 2, 12) - of.minY - min(of.height / 2, 12)
            ways = ways.map { $0.map { CGPoint(x: $0.x + x, y: $0.y + y) } }
            area = to
            return
        }
        func move(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            v <= a ? v + c - a : v >= b ? v + d - b : c + (v - a) * (d - c) / max(b - a, 0.001)
        }
        func move(_ p: CGPoint) -> CGPoint { CGPoint(x: move(p.x, of.minX, of.maxX, to.minX, to.maxX), y: move(p.y, of.minY, of.maxY, to.minY, to.maxY)) }
        ways = ways.map { $0.map(move) }
        let (a, b) = (move(area.origin), move(CGPoint(x: area.maxX, y: area.maxY)))
        area = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    /// A line should not go through words that are close to it, so a ring gets a bit larger, and a
    /// line under words moves a bit.
    private func clear(_ ways: inout [[CGPoint]], _ area: inout CGRect, _ c: Command) {
        guard let ground, let fit = c.fit, c.pen != "marker", let first = ways.first else { return }
        let box = first.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard box.width > 1 else { return }
        // How far the top, the bottom, the left and the right move out.
        typealias Room = (up: CGFloat, down: CGFloat, left: CGFloat, right: CGFloat)
        func moved(_ p: CGPoint, _ r: Room) -> CGPoint {
            let (x, y) = ((p.x - box.minX) / box.width, (p.y - box.minY) / max(box.height, 1))
            return CGPoint(x: p.x - r.left + x * (r.left + r.right), y: p.y - r.up + y * (r.up + r.down))
        }
        func best(_ tries: [Room]) -> Room {
            let cost = tries.map { r in ground.cuts(ways.flatMap { $0.map { moved($0, r) } }) + (abs(r.up) + abs(r.down) + abs(r.left) + abs(r.right)) / 400 }
            return tries[cost.indices.min { cost[$0] < cost[$1] }!]
        }
        var room: Room = (0, 0, 0, 0)
        if ["round", "frame", "wide"].contains(fit) {
            let steps: [CGFloat] = [0, 5, 10, 15]
            room = best(steps.flatMap { up in steps.map { (up, $0, 0, 0) } })
            // Between two words there is little room.
            let sides: [CGFloat] = fit == "round" ? [-10, -5, 0, 5] : [0, 5]
            room = best(sides.flatMap { left in sides.map { (room.up, room.down, left, $0) } })
        } else if ["words", "text"].contains(fit), box.height < 20 {
            room = best([0, -1.5, -3, 1.5, 3, 4.5].map { (-$0, $0, 0, 0) })
        }
        ways = ways.map { $0.map { moved($0, room) } }
        area = CGRect(x: area.minX - room.left, y: area.minY - room.up, width: area.width + room.left + room.right, height: area.height + room.up + room.down)
    }

    /// Words that Claude wants right here move a little if they would cover something and there is
    /// an empty place close by.
    private func free(_ box: CGRect, in room: CGRect) -> CGPoint {
        guard let ground else { return box.origin }
        func covers(_ box: CGRect) -> CGFloat {
            ground.busy(box) + (drawings.contains { $0.size > 0 && ties.bounds(of: $0).insetBy(dx: 5, dy: 4).intersects(box) } ? 0.2 : 0)
        }
        var best = (place: box.origin, cost: covers(box))
        guard best.cost > 0.02 else { return best.place }
        for y in stride(from: -90.0, through: 150, by: 15) {
            for x in stride(from: -120.0, through: 120, by: 30) {
                let moved = box.offsetBy(dx: x, dy: y)
                guard room.contains(moved) else { continue }
                let cost = covers(moved) + hypot(x, y) / 2500
                if cost < best.cost { best = (moved.origin, cost) }
            }
        }
        return best.place
    }

    /// Notices when the pen is done.
    private func rest() {
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(left + 0.1))
            if !Task.isCancelled { moving = false }
        }
    }

    /// A place next to `area` for something of this size: on the screen, clear of the other
    /// drawings, near, and covering as little as possible of `keep` and of what the picture shows.
    private func spot(for size: CGSize, beside area: CGRect, first: String, in room: CGRect, keep: [CGRect]) -> CGPoint {
        let (x, y) = (area.midX - size.width / 2, area.midY - size.height / 2)
        if first == "in" { return CGPoint(x: x, y: y) }
        let notes = drawings.filter { $0.size > 0 }.map { ties.bounds(of: $0).insetBy(dx: 4, dy: 4) }
        let lines = drawings.filter { $0.size == 0 }.flatMap { $0.strokes.filter { $0.tip != .marker }.flatMap(\.way) }
        var best = (place: CGPoint(x: x, y: area.maxY + 8), cost: CGFloat.infinity)
        for (rank, side) in [first, "right", "below", "above", "left"].enumerated() {
            for gap in [8.0, 22, 44, 80] {
                for shift in [0, -0.5, 0.5] {
                    var box = CGRect(origin: .zero, size: size)
                    let (across, down) = (shift * max(size.width - area.width, 0), shift * max(size.height - area.height, 0))
                    // Along the area, it may move to stay on the screen.
                    switch side {
                    case "below", "above":
                        box.origin = CGPoint(x: max(min(x + across, room.maxX - size.width), room.minX), y: side == "below" ? area.maxY + gap - 2 : area.minY - gap - size.height)
                    default:
                        box.origin = CGPoint(x: side == "right" ? area.maxX + gap + 2 : area.minX - gap - 2 - size.width, y: max(min(y + down, room.maxY - size.height), room.minY))
                    }
                    guard room.contains(box), !notes.contains(where: { $0.intersects(box) }) else { continue }
                    let covers = keep.map { $0.intersection(box) }.reduce(0) { $0 + ($1.isNull ? 0 : $1.width * $1.height) } / (size.width * size.height)
                    let own = lines.contains { box.insetBy(dx: -4, dy: -5).contains($0) } ? 1.0 : 0
                    // A row is often wider than its words, so the picture knows better.
                    let cost = (ground == nil ? 3 : 0.4) * covers + own + 9 * (ground?.busy(box.insetBy(dx: -2, dy: 0)) ?? 0) + gap / 130 + abs(shift) * 0.25 + (rank == 0 ? 0 : 0.18)
                    if cost < best.cost { best = (box.origin, cost) }
                }
            }
        }
        return best.place
    }

    // MARK: The pen

    /// Gives each stroke its time.
    private struct Pen {
        var time: TimeInterval
        var place: CGPoint?
        /// How many times faster than usual.
        let hurry: Double
        /// Seconds for one step of the hand while it writes.
        private var beat = 0.0
        /// What is so close belongs to the same words.
        private var near: CGFloat = 0

        init(time: TimeInterval, place: CGPoint?, hurry: Double) { (self.time, self.place, self.hurry) = (time, place, hurry) }

        private mutating func go(to start: CGPoint, end: CGPoint, seconds: Double) -> (start: TimeInterval, end: TimeInterval) {
            if let place { time += Glide(from: place, to: start).seconds * 0.7 / hurry }
            defer { (time, place) = (time + seconds / hurry, end) }
            return (time, time + seconds / hurry)
        }

        /// A long line is drawn faster than a short one, as an arm does it.
        mutating func line(_ way: [CGPoint], width: CGFloat, tip: Stroke.Tip, edge: CGFloat) -> Stroke {
            let trace = tip == .marker ? Track(way: Nib.even(way, 6), wide: Nib.even(way, 6).map { _ in width / 2 }, long: abs(way.last!.x - way[0].x))
                : Nib.trace(Nib.parts(way), width: width, reach: 70, step: 3.2, seed: way[0].x + way[0].y)
            let time = go(to: trace.way[0], end: trace.way.last!, seconds: 0.05 + trace.long.squareRoot() / 85)
            return Stroke(trace, tip: tip, edge: edge, start: time.start, end: time.end)
        }

        /// How fast it writes a text with so many letters.
        mutating func pace(_ words: Handwriting, letters: Int, em: CGFloat) {
            near = em * 1.5
            beat = (0.12 + Double(letters) / min(22 + Double(letters) * 0.3, 120)) / Double(max(words.long, 1))
        }

        mutating func mark(_ mark: Handwriting.Mark, from origin: CGPoint, edge: CGFloat) -> Stroke {
            let to = { (p: CGPoint) in CGPoint(x: p.x + origin.x, y: p.y + origin.y) }
            let first = to(mark.start)
            // The next letter is close by, so only a new line takes time to get to.
            if let place, hypot(place.x - first.x, place.y - first.y) < near {
                time += Double(hypot(place.x - first.x, place.y - first.y) * Handwriting.lift) * beat / hurry
                self.place = nil
            }
            let time = go(to: first, end: to(mark.end), seconds: Double(mark.long) * beat)
            switch mark {
            case .line(var trace):
                trace.way = trace.way.map(to)
                return Stroke(trace, tip: .pen, edge: edge, start: time.start, end: time.end)
            case .letter(let path):
                return Stroke(.letter(path.offsetBy(dx: origin.x, dy: origin.y)), way: [first, to(mark.end)], start: time.start, end: time.end)
            }
        }

        /// A sheet under words. It is there when the pen arrives.
        func paper(_ r: CGRect) -> Stroke {
            Stroke(.paper(Nib.sheet(r)), way: [r.origin, r.origin], start: time - (hurry.isInfinite ? 0.2 : 0.04), end: time + (hurry.isInfinite ? 0 : 0.14))
        }
    }

    /// Where the pen touches the screen right now, or nothing when it is done.
    func tip(at time: TimeInterval) -> CGPoint? {
        while queue.count > 1, queue[1].start <= time { queue.removeFirst() }
        guard let stroke = queue.first else { return nil }
        // What it is drawing can move under it.
        let on = drawings.first { $0.end >= time }.map { ties.shift(of: $0.id) } ?? .zero
        if time <= stroke.end { return steady(stroke.tip(at: time).moved(on), at: time, quick: stroke.end - stroke.start < 0.06) }
        guard queue.count > 1 else {
            queue = []
            return nil
        }
        let way = Glide(from: stroke.way.last!, to: queue[1].way[0])
        return steady(way.place(at: (time - stroke.end) / (queue[1].start - stroke.end) * way.seconds).moved(on), at: time, quick: true)
    }

    /// The tip follows each stroke. Where letters go faster than an eye can follow, it leaves out
    /// their smallest turns, or it would only tremble.
    private func steady(_ p: CGPoint, at time: TimeInterval, quick: Bool) -> CGPoint {
        defer { (last.at, last.place) = (time, hand(p, at: time, quick: quick)) }
        return hand(p, at: time, quick: quick)
    }

    private func hand(_ p: CGPoint, at time: TimeInterval, quick: Bool) -> CGPoint {
        let past = time - last.at
        guard quick, past >= 0, past < 0.1, hypot(p.x - last.place.x, p.y - last.place.y) < 60 else { return p }
        return Nib.mix(last.place, p, 1 - exp(-past / 0.022))
    }

    @ObservationIgnored private var last = (at: 0.0, place: CGPoint.zero)

    /// Where the mascot points while the person does what it shows: at the upper right of the
    /// ring, or as near to that as it can be without covering a note or what is in the ring.
    var target: CGPoint? {
        guard let mark = drawings.first(where: { $0.points && $0.size == 0 }) else { return nil }
        let ring = mark.strokes[0].way, body = CompanionView.small
        let keep = drawings.filter { $0.size > 0 }.map(ties.bounds) + [mark.bounds.insetBy(dx: 14 + mark.bounds.width / 8, dy: 26)]
        let free = ring.filter { p in !keep.contains { $0.intersects(CGRect(x: p.x, y: p.y, width: body, height: body)) } }
        return (free.isEmpty ? ring : free).max { $0.x * 2 - $0.y < $1.x * 2 - $1.y }?.moved(ties.shift(of: mark.id))
    }

    /// The pen stops after the letter or line that it is at.
    func stop() {
        let now = Self.now
        for i in drawings.indices { drawings[i].strokes.removeAll { $0.start > now } }
        drawings.removeAll { $0.strokes.isEmpty || $0.points }
        follow()
    }

    /// Takes everything off the screen, or only what points at something.
    func wipe(points: Bool = false) {
        guard drawings.contains(where: { $0.points || !points }) else { return }
        withAnimation(.easeOut(duration: 0.18)) { drawings.removeAll { $0.points || !points } }
        follow()
    }

    /// Lets go of some drawings, because what they lay on is gone.
    func drop(_ gone: Set<Int>) {
        withAnimation(.easeOut(duration: 0.18)) { drawings.removeAll { gone.contains($0.id) } }
        follow()
    }

    /// Keeps the pen to what is left of the drawings.
    private func follow() {
        queue = drawings.flatMap(\.strokes).filter { $0.end > Self.now }
        if queue.isEmpty { moving = false } else { rest() }
    }

    /// Where the X goes when the pointer is this near to a drawing.
    func cross(near p: CGPoint) -> CGPoint? {
        guard let bounds = drawings.first(where: { ties.shows($0.id) && $0.isNear(p.moved(ties.shift(of: $0.id), -1)) }).map(ties.bounds) else { return nil }
        return CGPoint(x: min(bounds.maxX, p.x + 60), y: max(bounds.minY, p.y - 60))
    }
}

/// The drawings, over the whole display.
struct InkView: View {
    let ink: Ink

    var body: some View {
        TimelineView(.animation(paused: !ink.moving)) { time in
            let now = ink.moving ? time.date.timeIntervalSinceReferenceDate : .infinity
            GeometryReader { _ in
                // All edges lie under all ink, so that no drawing cuts into another.
                ForEach([true, false], id: \.self) { edge in
                    ForEach(ink.drawings) { DrawingView(drawing: $0, time: min(now, $0.end), edge: edge).equatable().modifier(Tied(ties: ink.ties, id: $0.id)) }
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// A drawing that is done looks the same each time, and is not drawn again.
struct DrawingView: View, Equatable {
    let drawing: Drawing
    let time: TimeInterval
    let edge: Bool

    static func == (a: Self, b: Self) -> Bool {
        a.drawing.id == b.drawing.id && a.time == b.time && a.edge == b.edge && a.drawing.strokes.count == b.drawing.strokes.count
    }

    var body: some View {
        let box = drawing.bounds
        Canvas { c, _ in
            c.translateBy(x: -box.minX, y: -box.minY)
            // A soft end of the edge, so that it looks like light around the ink and not like a sticker.
            if edge, drawing.color.rim > 0 { c.addFilter(.shadow(color: drawing.color.edge, radius: drawing.color.rim * 0.7)) }
            drawing.draw(in: c, at: time, edge: edge)
        }
        .frame(width: box.width, height: box.height)
        .offset(x: box.minX, y: box.minY)
        .transition(.asymmetric(insertion: .identity, removal: .opacity))
    }
}

/// Wipes the drawings with a click.
struct CrossView: View {
    static let size: CGFloat = 40
    let wipe: () -> Void

    var body: some View {
        Button(action: wipe) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color(cgColor: Arrow.ink), in: .circle)
                .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Wipe the drawings")
        .frame(width: Self.size, height: Self.size)
    }
}
