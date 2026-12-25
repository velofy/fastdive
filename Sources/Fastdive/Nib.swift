import CoreGraphics
import SwiftUI

/// What one movement of the pen leaves behind: where it goes, in even steps of time, and how wide
/// the ink is there.
struct Track {
    var way: [CGPoint]
    /// Half of the width at each place.
    var wide: [CGFloat]
    /// How long the way feels to the hand. Bends and corners take more time than straight parts.
    var long: CGFloat
}

/// The pen. It slows down in bends, and leaves more ink there. It lands softly and lifts off
/// while it still moves, so lines begin and end thin.
enum Nib {
    /// A pen that goes through `parts`, which meet in corners. `reach` is the size of what it
    /// draws: a bend of that size is a wide one.
    static func trace(_ parts: [[CGPoint]], width: CGFloat, reach: CGFloat, step: CGFloat, lift: CGFloat = 3.2, thin: CGFloat = 0.3, seed: CGFloat = 0) -> Track {
        // Even steps along the way, with the corners in it.
        let fine = max(min(width * 0.22, step), 0.25)
        var (way, corners) = ([CGPoint](), Set<Int>())
        for part in parts where !part.isEmpty {
            if !way.isEmpty { corners.insert(way.count - 1) }
            way += even(way.isEmpty ? part : [way.last!] + part, fine).dropFirst(way.isEmpty ? 0 : 1)
        }
        let whole = CGFloat(max(way.count - 1, 0)) * fine
        guard whole > width * 0.9 else {
            // A dot is pressed onto the paper.
            let p = way.first ?? .zero, q = way.last ?? p
            return Track(way: [p, q], wide: [width * 0.64, width * 0.58], long: reach * 0.5)
        }
        let last = way.count - 1, span = max(Int(width * 0.6 / fine), 1)
        var speed = [CGFloat](repeating: 1, count: way.count)
        for i in 0...last {
            let (a, b) = (max(i - span, 0), min(i + span, last))
            guard a < i, i < b, !corners.contains(where: { $0 > a && $0 < b }) else { continue }
            let bend = abs(turn(way[a], way[i], way[b])) / (CGFloat(b - a) / 2 * fine)
            speed[i] = 1 / (1 + 0.5 * pow(bend * reach, 0.67))
        }
        for i in corners { speed[i] = 0.12 }
        (speed[0], speed[last]) = (0.3, 0.34)
        // A hand needs some way to get faster, and to slow down.
        let gain = 2 * fine / (reach * 0.55)
        for i in 1...last { speed[i] = min(speed[i], (speed[i - 1] * speed[i - 1] + gain).squareRoot()) }
        for i in (0..<last).reversed() { speed[i] = min(speed[i], (speed[i + 1] * speed[i + 1] + gain).squareRoot()) }

        var (wide, clock) = ([CGFloat](repeating: 0, count: way.count), [CGFloat](repeating: 0, count: way.count))
        let (land, off) = (min(width * 1.1, whole * 0.2), min(width * lift, whole * 0.32))
        for i in 0...last {
            let (a, b) = (way[max(i - 1, 0)], way[min(i + 1, last)]), far = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            // Down and to the right is heavier than up and to the right, as with any pen.
            let lean = ((b.y - a.y) * 0.86 + (b.x - a.x) * 0.2) / far
            let (into, out) = (CGFloat(i) * fine / land, CGFloat(last - i) * fine / off)
            let ends = (0.72 + 0.28 * ease(into)) * (thin + (1 - thin) * ease(out))
            let at = CGFloat(i) * fine / max(width, 1)
            let live = 0.045 * sin(at * 0.31 + seed) + 0.03 * sin(at * 0.83 + seed * 2.3)
            wide[i] = width / 2 * (0.88 + 0.22 * (1 - max(speed[i], 0.4)) + 0.12 * lean + live) * ends
            if i > 0 { clock[i] = clock[i - 1] + fine * 2 / (speed[i] + speed[i - 1]) }
        }
        // A corner is as thin as the lines that meet there, and no blob.
        for i in corners { for j in max(i - span, 0)...min(i + span, last) { wide[j] *= 0.88 + 0.12 * CGFloat(abs(i - j)) / CGFloat(span) } }
        let long = clock[last], count = max(Int((long / step).rounded(.up)), 4)
        var (out, press, j) = ([CGPoint](), [CGFloat](), 0)
        for k in 0...count {
            let time = long * CGFloat(k) / CGFloat(count)
            while j < last - 1, clock[j + 1] < time { j += 1 }
            let part = min(max((time - clock[j]) / max(clock[j + 1] - clock[j], 0.0001), 0), 1)
            out.append(mix(way[j], way[j + 1], part))
            press.append(wide[j] + (wide[j + 1] - wide[j]) * part)
        }
        return Track(way: out, wide: press, long: long)
    }

    /// The outline of the ink as far as the pen is, with `more` around it.
    static func outline(_ way: [CGPoint], _ wide: [CGFloat], part: Double = 1, more: CGFloat = 0) -> Path {
        let at = min(max(part, 0), 1) * Double(way.count - 1), whole = Int(at)
        var (points, radii) = (Array(way.prefix(whole + 1)), Array(wide.prefix(whole + 1)))
        if whole + 1 < way.count {
            points.append(mix(way[whole], way[whole + 1], at - Double(whole)))
            radii.append(wide[whole])
        }
        return Path { p in
            // One outline for each part between two corners. A round end closes it, and all of
            // them turn the same way, so that parts that overlap never cut a hole.
            var (left, right) = ([CGPoint](), [CGPoint]())
            func put(_ i: Int, _ n: CGPoint) {
                let r = radii[i] + more
                left.append(CGPoint(x: points[i].x + n.x * r, y: points[i].y + n.y * r))
                right.append(CGPoint(x: points[i].x - n.x * r, y: points[i].y - n.y * r))
            }
            func dot(_ i: Int) {
                let r = radii[i] + more
                p.addEllipse(in: CGRect(x: points[i].x - r, y: points[i].y - r, width: 2 * r, height: 2 * r))
            }
            /// Which way it goes after a point, turned to the side.
            func side(_ i: Int) -> CGPoint? {
                let (a, b) = (points[i], points[i + 1]), far = hypot(b.x - a.x, b.y - a.y)
                return far > 0.01 ? CGPoint(x: (b.y - a.y) / far, y: (a.x - b.x) / far) : nil
            }
            func close() {
                guard left.count > 1 else { return }
                p.addLines(left + right.reversed())
                p.closeSubpath()
            }
            dot(0)
            var n: CGPoint?
            for i in 0..<points.count - 1 {
                guard let next = side(i) else { continue }
                if let n, left.count > 0 {
                    let turn = n.x * next.x + n.y * next.y, both = hypot(n.x + next.x, n.y + next.y)
                    if turn < 0.8 {
                        put(i, n)
                        close()
                        dot(i)
                        (left, right) = ([], [])
                        put(i, next)
                    } else {
                        put(i, CGPoint(x: (n.x + next.x) / both, y: (n.y + next.y) / both))
                        // In a narrow bend the inner side folds, and the dot covers that.
                        if turn < 0.985 { dot(i) }
                    }
                } else {
                    put(i, next)
                }
                n = next
            }
            if let n { put(points.count - 1, n) }
            close()
            dot(points.count - 1)
        }
    }

    /// The same, in dashes.
    static func dashes(_ way: [CGPoint], _ wide: [CGFloat], part: Double = 1, more: CGFloat = 0) -> Path {
        var (path, dash, from, at) = (Path(), 0, 0, CGFloat(0))
        let last = Int(min(max(part, 0), 1) * Double(way.count - 1))
        guard last > 0 else { return path }
        for i in 1...last {
            at += hypot(way[i].x - way[i - 1].x, way[i].y - way[i - 1].y)
            // Drawn for 10 points, and lifted for 8. A hand is not exact.
            let long: CGFloat = dash % 2 == 0 ? 10 + 1.5 * sin(CGFloat(dash) * 2.1) : 8
            if at >= long || i == last {
                if dash % 2 == 0, i > from { path.addPath(outline(Array(way[from...i]), Array(wide[from...i]), more: more)) }
                (dash, from, at) = (dash + 1, i, 0)
            }
        }
        return path
    }

    /// The wide stroke of a marker with a slanted tip, from the left to the right.
    static func swipe(_ way: [CGPoint], _ wide: [CGFloat], part: Double = 1) -> Path {
        let at = min(max(part, 0), 1) * Double(way.count - 1), whole = Int(at)
        var points = Array(way.prefix(whole + 1))
        if whole + 1 < way.count { points.append(mix(way[whole], way[whole + 1], at - Double(whole))) }
        guard points.count > 1, let r = wide.first else { return Path() }
        let lean = r * 0.22
        let top = points.map { CGPoint(x: $0.x + lean, y: $0.y - r + 0.5 * sin($0.x / 19 + $0.y)) }
        let bottom = points.map { CGPoint(x: $0.x - lean, y: $0.y + r + 0.6 * sin($0.x / 27)) }
        return Path { p in
            p.addLines(top + bottom.reversed())
            p.closeSubpath()
        }.strokedPath(StrokeStyle(lineWidth: 3, lineJoin: .round)).union(Path { p in
            p.addLines(top + bottom.reversed())
            p.closeSubpath()
        })
    }

    /// A sheet with corners that somebody has cut by hand.
    static func sheet(_ r: CGRect) -> Path {
        let c = min(r.height * 0.3, 12)
        var random = Wobble(seed: UInt64(abs(r.minX * 7 + r.minY * 13)))
        func near(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x + random.next() * 1.2, y: y + random.next() * 1.2) }
        let corners = [near(r.minX, r.minY), near(r.maxX, r.minY), near(r.maxX, r.maxY), near(r.minX, r.maxY)]
        return Path { p in
            p.move(to: mix(corners[0], corners[1], 0.5))
            for i in 1...4 { p.addArc(tangent1End: corners[i % 4], tangent2End: corners[(i + 1) % 4], radius: c) }
            p.closeSubpath()
        }
    }

    // MARK: Curves

    /// A given line in parts between its corners, with rounder bends.
    static func parts(_ way: [CGPoint]) -> [[CGPoint]] {
        var (out, part) = ([[CGPoint]](), [way[0]])
        for i in 1..<way.count {
            part.append(way[i])
            if i + 1 < way.count, abs(turn(way[i - 1], way[i], way[i + 1])) > 0.9 {
                out.append(part)
                part = [way[i]]
            }
        }
        return (out + [part]).map { round($0) }
    }

    /// Goes through all points, and has twice as many of them again and again.
    private static func round(_ way: [CGPoint]) -> [CGPoint] {
        guard way.count > 2 else { return way }
        var out = [way[0]]
        for i in 0..<way.count - 1 {
            let (a, b, c, d) = (way[max(i - 1, 0)], way[i], way[i + 1], way[min(i + 2, way.count - 1)])
            for t in [0.25, 0.5, 0.75] as [CGFloat] {
                let (t2, t3) = (t * t, t * t * t)
                let (h0, h1, h2, h3) = (-t3 + 2 * t2 - t, 3 * t3 - 5 * t2 + 2, -3 * t3 + 4 * t2 + t, t3 - t2)
                out.append(CGPoint(x: (h0 * a.x + h1 * b.x + h2 * c.x + h3 * d.x) / 2, y: (h0 * a.y + h1 * b.y + h2 * c.y + h3 * d.y) / 2))
            }
            out.append(c)
        }
        return out
    }

    /// The curve that a good pen makes through these points, after John Hobby's rules for METAFONT.
    static func curve(_ z: [CGPoint], step: CGFloat) -> [CGPoint] {
        let n = z.count - 1
        guard n > 0 else { return z }
        guard n > 1 else { return [z[0], z[1]] }
        let d = (0..<n).map { max(hypot(z[$0 + 1].x - z[$0].x, z[$0 + 1].y - z[$0].y), 0.001) }
        let psi = (0...n).map { $0 == 0 || $0 == n ? 0 : turn(z[$0 - 1], z[$0], z[$0 + 1]) }
        // The angle at each point, by elimination. At both ends the curve is nearly a circle.
        var (up, value) = ([CGFloat](repeating: 1, count: n + 1), [CGFloat](repeating: -psi[1], count: n + 1))
        for k in 1..<n {
            let (a, b, c, e) = (1 / d[k - 1], 2 / d[k - 1], 2 / d[k], 1 / d[k])
            let below = b + c - a * up[k - 1]
            up[k] = e / below
            value[k] = (-b * psi[k] - e * psi[k + 1] - a * value[k - 1]) / below
        }
        var theta = [CGFloat](repeating: 0, count: n + 1)
        theta[n] = -value[n - 1] / (1 - up[n - 1])
        for k in (0..<n).reversed() { theta[k] = value[k] - up[k] * theta[k + 1] }
        var out = [z[0]]
        for k in 0..<n {
            let (t, f) = (theta[k], -psi[k + 1] - theta[k + 1])
            let (a, b) = (z[k], z[k + 1]), way = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let (r, s) = (pull(t, f) / 3, pull(f, t) / 3)
            let c1 = CGPoint(x: a.x + r * (way.x * cos(t) - way.y * sin(t)), y: a.y + r * (way.y * cos(t) + way.x * sin(t)))
            let c2 = CGPoint(x: b.x - s * (way.x * cos(f) + way.y * sin(f)), y: b.y - s * (way.y * cos(f) - way.x * sin(f)))
            let steps = max(Int((d[k] * 1.15 / step).rounded(.up)), 2)
            for i in 1...steps {
                let t = CGFloat(i) / CGFloat(steps), u = 1 - t
                let (w0, w1, w2, w3) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                out.append(CGPoint(x: w0 * a.x + w1 * c1.x + w2 * c2.x + w3 * b.x, y: w0 * a.y + w1 * c1.y + w2 * c2.y + w3 * b.y))
            }
        }
        return out
    }

    /// How far a curve goes out before it bends.
    private static func pull(_ t: CGFloat, _ f: CGFloat) -> CGFloat {
        let a = 2.0.squareRoot() * (sin(t) - sin(f) / 16) * (sin(f) - sin(t) / 16) * (cos(t) - cos(f))
        let c = (3 - 5.0.squareRoot()) / 2
        return min(max((2 + a) / (1 + (1 - c) * cos(t) + c * cos(f)), 0.3), 4)
    }

    /// The angle by which the way turns at `b`.
    static func turn(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
        let (u, v) = (CGPoint(x: b.x - a.x, y: b.y - a.y), CGPoint(x: c.x - b.x, y: c.y - b.y))
        return atan2(u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y)
    }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ part: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }

    private static func ease(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0), 1)
        return t * (2 - t)
    }

    /// The same way in even steps.
    static func even(_ way: [CGPoint], _ step: CGFloat) -> [CGPoint] {
        guard way.count > 1 else { return way }
        var (out, rest) = ([way[0]], step)
        for (a, b) in zip(way, way.dropFirst()) {
            let far = hypot(b.x - a.x, b.y - a.y)
            var at = rest
            while at <= far, far > 0 {
                out.append(mix(a, b, at / far))
                at += step
            }
            rest = at - far
        }
        let (end, tail) = (way.last!, out.last!)
        if hypot(end.x - tail.x, end.y - tail.y) > step * 0.3 || out.count == 1 { out.append(end) } else { out[out.count - 1] = end }
        return out
    }
}
