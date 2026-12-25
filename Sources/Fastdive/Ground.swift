import AppKit

/// What the pen writes on: the last picture of the screen, only as light and dark. It tells which
/// ink can be read there, which place is empty, and where the words begin and end.
struct Ground: Sendable {
    private let gray: [UInt8]
    private let w, h: Int
    /// Pixels for one point of the display.
    private let scale: CGFloat
    /// How many edges there are in each square of 8 pixels.
    private let edges: [UInt8]
    private static let cell = 8

    init?(_ image: CGImage, width: CGFloat) {
        (w, h, scale) = (image.width, image.height, CGFloat(image.width) / max(width, 1))
        guard w > 16, h > 16 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let done = gray.withUnsafeMutableBytes { bytes in
            guard let c = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard done else { return nil }
        let (w, h, cell) = (w, h, Self.cell), across = (w + cell - 1) / cell
        var edges = [UInt8](repeating: 0, count: across * ((h + cell - 1) / cell))
        gray.withUnsafeBufferPointer { g in
            for y in 0..<h - 1 {
                for x in 0..<w - 1 {
                    let i = y * w + x, p = Int(g[i])
                    if abs(p - Int(g[i + 1])) > 20 || abs(p - Int(g[i + w])) > 20 { edges[y / cell * across + x / cell] += 1 }
                }
            }
        }
        (self.gray, self.edges) = (gray, edges)
    }

    init?(_ picture: Data, width: CGFloat) {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(image, width: width)
    }

    /// How light it is at these places, from 0 to 1.
    func light(_ places: [CGPoint]) -> CGFloat {
        guard !places.isEmpty else { return 1 }
        let sum = places.reduce(0) { $0 + Int(at(Int($1.x * scale), Int($1.y * scale))) }
        return CGFloat(sum) / CGFloat(places.count) / 255
    }

    func light(_ r: CGRect) -> CGFloat {
        light((0..<6).flatMap { y in (0..<12).map { CGPoint(x: r.minX + r.width * (CGFloat($0) + 0.5) / 12, y: r.minY + r.height * (CGFloat(y) + 0.5) / 6) } })
    }

    /// How much there is to see in a part of the screen: 0 is empty, and text is near 0.2.
    func busy(_ r: CGRect) -> CGFloat {
        let cell = CGFloat(Self.cell), across = (w + Self.cell - 1) / Self.cell, down = edges.count / across
        let (x0, x1) = (max(Int(r.minX * scale / cell), 0), min(Int(r.maxX * scale / cell), across - 1))
        let (y0, y1) = (max(Int(r.minY * scale / cell), 0), min(Int(r.maxY * scale / cell), down - 1))
        guard x0 <= x1, y0 <= y1 else { return 0 }
        var sum = 0
        for y in y0...y1 { for x in x0...x1 { sum += Int(edges[y * across + x]) } }
        return CGFloat(sum) / CGFloat((x1 - x0 + 1) * (y1 - y0 + 1) * Self.cell * Self.cell)
    }

    /// How much of a line goes through letters and edges, from 0 to 1.
    func cuts(_ way: [CGPoint]) -> CGFloat {
        let near = max(Int(1.5 * scale), 1)
        let hits = way.filter { p in
            let (x, y) = (Int(p.x * scale), Int(p.y * scale))
            var (low, high) = (255, 0)
            for (i, j) in [(0, 0), (near, 0), (-near, 0), (0, near), (0, -near)] {
                let g = Int(at(x + i, y + j))
                (low, high) = (min(low, g), max(high, g))
            }
            return high - low > 40
        }
        return CGFloat(hits.count) / CGFloat(max(way.count, 1))
    }

    /// The part of `r` that has something in it. With `grow`, words that `r` cuts belong to it as a
    /// whole. Where the ground is not even, as in a photo, or empty, it stays as it is.
    func snug(_ r: CGRect, grow: Bool) -> CGRect {
        var (x0, x1) = (max(Int(r.minX * scale), 1), min(Int(r.maxX * scale), w - 2))
        var (y0, y1) = (max(Int(r.minY * scale), 1), min(Int(r.maxY * scale), h - 2))
        guard x1 - x0 > 3, y1 - y0 > 3 else { return r }
        var counts = [Int](repeating: 0, count: 32)
        for y in y0...y1 { for x in x0...x1 { counts[Int(gray[y * w + x]) / 8] += 1 } }
        let most = counts.indices.max { counts[$0] < counts[$1] }!
        let near = counts[max(most - 1, 0)...min(most + 1, 31)].reduce(0, +)
        guard near * 100 > 62 * (x1 - x0 + 1) * (y1 - y0 + 1) else { return r }
        let ground = most * 8 + 4
        func ink(_ x: Int, _ y: Int) -> Bool { abs(Int(at(x, y)) - ground) > 44 }
        func column(_ x: Int) -> Bool { (y0...y1).contains { ink(x, $0) } }
        func row(_ y: Int) -> Bool { (x0...x1).contains { ink($0, y) } }
        if grow {
            // As far as the word goes on. What goes on for longer is a line, and no word.
            func reach(_ from: Int, _ step: Int, _ far: Int, _ gap: Int, _ has: (Int) -> Bool) -> Int {
                var (end, at) = (from, from)
                while abs(at - from) <= far {
                    if has(at) { end = at } else if abs(at - end) > gap { return end }
                    at += step
                }
                return from
            }
            (y0, y1) = (reach(y0, -1, Int(9 * scale), 1, row), reach(y1, 1, Int(9 * scale), 1, row))
            // The height of a line of words tells how wide the room between two words is.
            var (run, high) = (0, 0)
            for y in y0...y1 { (run, high) = row(y) ? (run + 1, max(high, run + 1)) : (0, high) }
            let far = min(max(high * 6, Int(40 * scale)), Int(120 * scale)), gap = min(max(high * 2 / 9, 2), Int(7 * scale))
            (x0, x1) = (reach(x0, -1, far, gap, column), reach(x1, 1, far, gap, column))
        }
        while x0 < x1, !column(x0) { x0 += 1 }
        while x1 > x0, !column(x1) { x1 -= 1 }
        guard x1 - x0 > 2 else { return r }
        while y0 < y1, !row(y0) { y0 += 1 }
        while y1 > y0, !row(y1) { y1 -= 1 }
        return CGRect(x: CGFloat(x0) / scale, y: CGFloat(y0) / scale, width: CGFloat(x1 - x0 + 1) / scale, height: CGFloat(y1 - y0 + 1) / scale)
    }

    private func at(_ x: Int, _ y: Int) -> UInt8 { gray[min(max(y, 0), h - 1) * w + min(max(x, 0), w - 1)] }
}
