import CoreGraphics

/// Finds the way of the pen in the letters of a font: the lines in the middle of their shapes. So
/// scripts for which `Hand` has no letters are written too, and not only shown.
enum Bones {
    /// Pixels for one line of words. More does not look better, and takes longer.
    private static let fine: CGFloat = 96

    private struct Edge {
        var ends: [Int]
        /// From the first end to the second one.
        var way: [CGPoint]
        var gone = false
    }

    /// The strokes of a word whose shapes are `path`, in the order in which a hand writes them.
    static func strokes(_ shapes: CGPath, em: CGFloat, backwards: Bool) -> [[[CGPoint]]] {
        let (path, dots) = dots(shapes, em: em)
        let box = path.boundingBoxOfPath
        let scale = fine / em
        let (w, h) = (Int(box.width * scale) + 7, Int(box.height * scale) + 7)
        guard !path.isEmpty else { return order(dots, em: em, backwards: backwards).map { [$0] } }
        guard !box.isEmpty, w < 4000, h < 1000 else { return [] }
        var ink = [UInt8](repeating: 0, count: w * h)
        ink.withUnsafeMutableBytes { bytes in
            guard let c = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            // The first row is the top one, as in the path.
            c.translateBy(x: 3, y: CGFloat(h) - 3)
            c.scaleBy(x: scale, y: -scale)
            c.translateBy(x: -box.minX, y: -box.minY)
            c.setFillColor(gray: 1, alpha: 1)
            c.addPath(path)
            c.fillPath()
        }
        for i in ink.indices { ink[i] = ink[i] > 110 ? 1 : 0 }
        let area = ink.count { $0 == 1 }
        thin(&ink, w)
        // Half of the width of the font's lines.
        let half = CGFloat(area) / CGFloat(max(ink.count { $0 == 1 }, 1)) / 2
        let (nodes, edges) = graph(ink, w, half: half)
        let all = join(nodes, edges, half: half)
        // What is left between two crossings lies under the ink of the others.
        let lines = all.indices.filter { i in
            guard length(all[i]) < half * 2.2, let a = all[i].first, let b = all[i].last else { return true }
            let middle = Nib.mix(a, b, 0.5)
            return !all.indices.contains { j in j != i && length(all[j]) > half * 2.2 && all[j].contains { hypot($0.x - middle.x, $0.y - middle.y) < half * 1.5 } }
        }.map { all[$0] }
        let ways = lines.map { line in line.map { CGPoint(x: ($0.x - 2.5) / scale + box.minX, y: ($0.y - 2.5) / scale + box.minY) } }
        return order(ways + dots, em: em, backwards: backwards).map { parts($0, half: half / scale) }
    }

    /// Takes the dots out. They are often so close to a line that they would become one with it,
    /// and a word without its dot is another word.
    private static func dots(_ shapes: CGPath, em: CGFloat) -> (rest: CGPath, dots: [[CGPoint]]) {
        var parts: [CGMutablePath] = []
        shapes.applyWithBlock { e in
            let (type, p) = (e.pointee.type, e.pointee.points)
            if type == .moveToPoint || parts.isEmpty { parts.append(CGMutablePath()) }
            switch type {
            case .moveToPoint: parts.last!.move(to: p[0])
            case .addLineToPoint: parts.last!.addLine(to: p[0])
            case .addQuadCurveToPoint: parts.last!.addQuadCurve(to: p[1], control: p[0])
            case .addCurveToPoint: parts.last!.addCurve(to: p[2], control1: p[0], control2: p[1])
            default: parts.last!.closeSubpath()
            }
        }
        let boxes = parts.map(\.boundingBoxOfPath), rest = CGMutablePath()
        func tips(_ i: Int, _ more: CGFloat) -> [CGPoint] {
            let (box, x, y) = (boxes[i], boxes[i].width / 2 + more, boxes[i].height / 2 + more)
            return [(x, 0), (-x, 0), (0, y), (0, -y)].map { CGPoint(x: box.midX + $0.0, y: box.midY + $0.1) }
        }
        // Small and round, or square on one of its corners as in Arabic. A short line has nothing there.
        let small = parts.indices.map { i in
            let long = max(boxes[i].width, boxes[i].height)
            return long > 0 && long < em * 0.17 && min(boxes[i].width, boxes[i].height) > long * 0.6 && tips(i, -long * 0.1).allSatisfy { parts[i].contains($0) }
        }
        var dots: [[CGPoint]] = []
        for i in parts.indices {
            let middle = CGPoint(x: boxes[i].midX, y: boxes[i].midY), others = CGMutablePath()
            if small[i] { for j in parts.indices where !small[j] && boxes[j].intersects(boxes[i].insetBy(dx: -em * 0.01, dy: -em * 0.01)) { others.addPath(parts[j]) } }
            // Neither a hole in another part, nor a piece that touches one.
            if small[i], !(tips(i, em * 0.005) + [middle]).contains(where: { others.contains($0) }) { dots.append([middle, middle]) } else { rest.addPath(parts[i]) }
        }
        return (rest, dots)
    }

    // MARK: Thinner and thinner

    /// Takes pixels off all sides until only a line is left, after Zhang and Suen.
    private static func thin(_ ink: inout [UInt8], _ w: Int) {
        let around = [-w, -w + 1, 1, w + 1, w, w - 1, -1, -w - 1]
        var rest = ink.indices.filter { ink[$0] == 1 }
        ink.withUnsafeMutableBufferPointer { ink in
            /// How many neighbours it has, and how often they change from off to on around it.
            func look(_ i: Int) -> (count: Int, turns: Int) {
                var (count, turns, before) = (0, 0, ink[i + around[7]])
                for o in around {
                    let now = ink[i + o]
                    count += Int(now)
                    if now == 1, before == 0 { turns += 1 }
                    before = now
                }
                return (count, turns)
            }
            var changed = true
            while changed {
                changed = false
                for pass in 0...1 {
                    var off: [Int] = []
                    for i in rest where ink[i] == 1 {
                        let (n, e, s, o) = (ink[i - w], ink[i + 1], ink[i + w], ink[i - 1])
                        guard pass == 0 ? n & e & s == 0 && e & s & o == 0 : n & e & o == 0 && n & s & o == 0 else { continue }
                        let (count, turns) = look(i)
                        if count >= 2, count <= 6, turns == 1 { off.append(i) }
                    }
                    for i in off { ink[i] = 0 }
                    if !off.isEmpty { changed = true }
                }
                rest.removeAll { ink[$0] == 0 }
            }
            // Steps of the line that are two pixels thick.
            for i in rest where look(i).turns == 1 {
                let (n, e, s, o) = (ink[i - w], ink[i + 1], ink[i + w], ink[i - 1])
                let corner = n & e | e & s | s & o | o & n
                if corner == 1, look(i).count <= 3, look(i).count > 1 { ink[i] = 0 }
            }
        }
    }

    // MARK: Lines and where they meet

    private static func graph(_ ink: [UInt8], _ w: Int, half: CGFloat) -> ([CGPoint], [Edge]) {
        let around = [-w, 1, w, -1, -w + 1, w + 1, w - 1, -w - 1]
        let on = ink.indices.filter { ink[$0] == 1 }
        func near(_ i: Int) -> [Int] { around.map { i + $0 }.filter { ink[$0] == 1 } }
        func place(_ i: Int) -> CGPoint { CGPoint(x: CGFloat(i % w), y: CGFloat(i / w)) }
        /// A place where lines end or meet. Meeting pixels that touch are one place.
        var (node, nodes) = ([Int: Int](), [CGPoint]())
        func turns(_ i: Int) -> Int {
            let ring = [-w, -w + 1, 1, w + 1, w, w - 1, -1, -w - 1].map { ink[i + $0] }
            return (0..<8).count { ring[$0] == 1 && ring[($0 + 7) % 8] == 0 }
        }
        let meets = Set(on.filter { turns($0) > 2 })
        for i in on where node[i] == nil && meets.contains(i) {
            var (all, at) = ([i], 0)
            node[i] = nodes.count
            while at < all.count {
                for j in near(all[at]) where meets.contains(j) && node[j] == nil {
                    node[j] = nodes.count
                    all.append(j)
                }
                at += 1
            }
            let sum = all.map(place).reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
            nodes.append(CGPoint(x: sum.x / CGFloat(all.count), y: sum.y / CGFloat(all.count)))
        }
        for i in on where node[i] == nil && near(i).count <= 1 {
            node[i] = nodes.count
            nodes.append(place(i))
        }
        var (edges, seen) = ([Edge](), Set<Int>())
        func walk(from start: Int, _ first: Int) {
            var (way, before, at) = ([place(start), place(first)], start, first)
            seen.insert(first)
            while node[at] == nil {
                let next = near(at).filter { $0 != before && (node[$0] != nil && node[$0] != node[before] || !seen.contains($0)) }
                guard let to = next.first(where: { node[$0] != nil }) ?? next.first else { break }
                (before, at) = (at, to)
                if node[at] == nil { seen.insert(at) }
                way.append(place(at))
            }
            guard let a = node[start] else { return }
            if let b = node[at] {
                edges.append(Edge(ends: [a, b], way: [nodes[a]] + way.dropFirst().dropLast() + [nodes[b]]))
            } else {
                nodes.append(way.last!)
                edges.append(Edge(ends: [a, nodes.count - 1], way: way))
            }
        }
        for i in on where node[i] != nil {
            for j in near(i) where node[j] != node[i] && !seen.contains(j) {
                if let b = node[j] {
                    if node[i]! < b { edges.append(Edge(ends: [node[i]!, b], way: [nodes[node[i]!], nodes[b]])) }
                } else {
                    walk(from: i, j)
                }
            }
            // A dot.
            if near(i).isEmpty { edges.append(Edge(ends: [node[i]!, node[i]!], way: [place(i), place(i)])) }
        }
        // Rings have no end.
        for i in on where node[i] == nil && !seen.contains(i) {
            node[i] = nodes.count
            nodes.append(place(i))
            seen.insert(i)
            if let j = near(i).first(where: { !seen.contains($0) }) { walk(from: i, j) }
        }
        // Short hairs come from the corners of the shapes, and no pen has drawn them.
        func ends(_ n: Int) -> Int { edges.reduce(0) { $0 + ($1.gone ? 0 : $1.ends.count { $0 == n }) } }
        for i in edges.indices where edges[i].ends[0] != edges[i].ends[1] {
            let count = edges[i].ends.map(ends), long = length(edges[i].way)
            if count.min() == 1, count.max()! > 2, long < half * 1.7 { edges[i].gone = true }
        }
        // Where two lines cross, their middle lines often meet twice.
        for i in edges.indices where !edges[i].gone && edges[i].ends[0] != edges[i].ends[1] {
            let (a, b) = (edges[i].ends[0], edges[i].ends[1])
            guard length(edges[i].way) < half * 1.7, ends(a) > 2, ends(b) > 2 else { continue }
            nodes[a] = Nib.mix(nodes[a], nodes[b], 0.5)
            edges[i].gone = true
            for j in edges.indices { edges[j].ends = edges[j].ends.map { $0 == b ? a : $0 } }
        }
        return (nodes, edges.filter { !$0.gone })
    }

    private static func length(_ way: [CGPoint]) -> CGFloat { zip(way, way.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

    /// Puts edges together to the lines that a hand draws: where some meet, those that go straight
    /// on belong together.
    private static func join(_ nodes: [CGPoint], _ edges: [Edge], half: CGFloat) -> [[CGPoint]] {
        // The end of an edge is its number times two, and one more for its second end.
        var partner: [Int: Int] = [:]
        func out(_ end: Int) -> [CGPoint] { end % 2 == 0 ? edges[end / 2].way : edges[end / 2].way.reversed() }
        func way(_ end: Int) -> CGFloat {
            let all = Nib.even(out(end), 1)
            let (a, b) = (all[min(Int(half * 0.9), all.count - 1) / (all.count < Int(half * 3) ? 2 : 1)], all[min(Int(half * 3), all.count - 1)])
            return atan2(b.y - a.y, b.x - a.x)
        }
        var meets: [Int: [Int]] = [:]
        for (i, edge) in edges.enumerated() { for k in 0...1 { meets[edge.ends[k], default: []].append(i * 2 + k) } }
        for (_, all) in meets where all.count > 1 {
            let ways = all.map(way)
            var pairs: [(CGFloat, Int, Int)] = []
            for i in all.indices { for j in all.indices where j > i { pairs.append((abs(abs(remainder(ways[i] - ways[j], 2 * .pi)) - .pi), all[i], all[j])) } }
            for (turn, a, b) in pairs.sorted(by: { $0.0 < $1.0 }) where partner[a] == nil && partner[b] == nil && (turn < 0.95 || all.count == 2) { (partner[a], partner[b]) = (b, a) }
        }
        /// An edge without the part where the other line bends it.
        func clean(_ i: Int) -> [CGPoint] {
            var way = edges[i].way
            guard way.count > 3 else { return way }
            // The way ends at its second end, and turned around at its first one.
            for k in [1, 0] {
                if (meets[edges[i].ends[k]]?.count ?? 0) > 2, length(way) > half * 2.6 {
                    let node = nodes[edges[i].ends[k]]
                    way.removeAll { hypot($0.x - node.x, $0.y - node.y) < half * 1.05 }
                    if partner[i * 2 + k] == nil { way.append(node) }
                }
                way.reverse()
            }
            return way
        }
        var (used, lines) = (Set<Int>(), [[CGPoint]]())
        func follow(_ start: Int) {
            var (end, line) = (start, [CGPoint]())
            while used.insert(end / 2).inserted {
                let part = clean(end / 2)
                line += end % 2 == 0 ? part : part.reversed()
                guard let next = partner[end ^ 1] else { break }
                end = next
            }
            // A ring is closed. Other lines end a bit before the end of the shape.
            if partner[end ^ 1] == start, let first = line.first { line.append(first) } else if line.count > 6 {
                for _ in 0...1 {
                    let (a, b) = (line[min(Int(half * 1.6), line.count - 1)], line[0]), far = max(hypot(b.x - a.x, b.y - a.y), 1)
                    line.insert(CGPoint(x: b.x + (b.x - a.x) / far * half * 0.5, y: b.y + (b.y - a.y) / far * half * 0.5), at: 0)
                    line.reverse()
                }
            }
            lines.append(line)
        }
        for end in 0..<edges.count * 2 where partner[end] == nil && !used.contains(end / 2) { follow(end) }
        for i in edges.indices where !used.contains(i) { follow(i * 2) }
        return lines
    }

    // MARK: As a hand does it

    /// From left to right, and the long line over the letters of a Hindi word at the end.
    private static func order(_ ways: [[CGPoint]], em: CGFloat, backwards: Bool) -> [[CGPoint]] {
        let side: CGFloat = backwards ? -1 : 1
        let turned = ways.filter { !$0.isEmpty }.map { way -> [CGPoint] in
            let (a, b) = (way[0], way[way.count - 1])
            return a.x * side + a.y * 0.7 <= b.x * side + b.y * 0.7 ? way : way.reversed()
        }
        func isRoof(_ way: [CGPoint]) -> Bool {
            let (a, b) = (way[0], way[way.count - 1])
            return abs(b.x - a.x) > em * 0.42 && abs(b.y - a.y) < em * 0.06 && length(way) < abs(b.x - a.x) * 1.06
        }
        func place(_ way: [CGPoint]) -> CGFloat { (way.map { $0.x * side }.min() ?? 0) + (isRoof(way) ? 1e5 : 0) }
        return turned.sorted { place($0) < place($1) }
    }

    /// A smooth line in parts between its corners.
    private static func parts(_ way: [CGPoint], half: CGFloat) -> [[CGPoint]] {
        guard length(way) > half * 1.6 else { return [way] }
        let all = Nib.even(way, half * 0.6)
        guard all.count > 6 else { return [[all[0], all[all.count - 1]]] }
        // The sharpest place of each turn is the corner.
        let turns = all.indices.map { i in i < 4 || i > all.count - 5 ? 0 : abs(Nib.turn(all[i - 4], all[i], all[i + 4])) }
        let corners = all.indices.filter { i in turns[i] > 1.25 && turns[i] >= turns[max(i - 5, 0)...min(i + 5, all.count - 1)].max()! && turns[i] > turns[max(i - 5, 0)..<i].max() ?? 0 }
        var (out, from) = ([[CGPoint]](), 0)
        for to in corners + [all.count - 1] {
            var part = Array(all[from...to])
            for _ in 0..<5 {
                let old = part
                for i in part.indices.dropFirst().dropLast() { part[i] = CGPoint(x: (old[i - 1].x + 2 * old[i].x + old[i + 1].x) / 4, y: (old[i - 1].y + 2 * old[i].y + old[i + 1].y) / 4) }
            }
            out.append(part)
            from = to
        }
        return out
    }
}
