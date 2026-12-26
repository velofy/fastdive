import SwiftUI

/// The colours of the control panel. They are those of the site: paper by day, deep petrol at
/// night, and the same wall behind both.
extension Color {
    static let paper = Color(day: 0xFAF8F2, night: 0x11242D)
    static let ink = Color(day: 0x17130C, night: 0xF7F4EC)
    /// The words that explain.
    static let quiet = ink.opacity(0.66)
    /// The words on the wall.
    static let chalk = Color(red: 0.984, green: 0.973, blue: 0.945)

    private init(day: Int, night: Int) {
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: night) : NSColor(hex: day) })
    }
}

private extension NSColor {
    convenience init(hex: Int) { self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
}

/// Loose sheets of coloured paper, out of focus and full of grain, as on the site.
struct Wall: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Image(decorative: Self.field, scale: 1).resizable().interpolation(.high)
            Image(decorative: Self.grain, scale: 2).resizable(resizingMode: .tile)
            Color.black.opacity(scheme == .dark ? 0.08 : 0)
        }
        .accessibilityHidden(true)
    }

    private struct Sheet { let x, y, w, h, turn: Float; let ink: SIMD3<Float>; let much: Float }

    private static func ink(_ hex: Int) -> SIMD3<Float> { SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) / 255 }

    /// The words stand on the upper left, so the light ones lie below them.
    private static let sheets = [
        Sheet(x: 0.05, y: 0.18, w: 0.34, h: 0.26, turn: 0.35, ink: ink(0x235468), much: 0.8),
        Sheet(x: 0.7, y: 0.1, w: 0.5, h: 0.3, turn: -0.3, ink: ink(0x29637A), much: 0.8),
        Sheet(x: 0.3, y: 0.62, w: 0.4, h: 0.2, turn: 0.7, ink: ink(0x143443), much: 0.9),
        Sheet(x: 0.86, y: 0.66, w: 0.26, h: 0.4, turn: 0.3, ink: ink(0x235468), much: 0.8),
        Sheet(x: 0.02, y: 1.02, w: 0.26, h: 0.13, turn: -0.5, ink: ink(0x5F98A6), much: 0.75),
        Sheet(x: 0.13, y: 1.1, w: 0.2, h: 0.11, turn: -0.28, ink: ink(0xD9B98A), much: 0.85),
    ]

    /// Small, because nothing in it is sharp.
    private static let field: CGImage = picture(240, 180) { x, y in
        let at = SIMD2(Float(x) / 180, Float(y) / 180)
        var c = ink(0x1B4152)
        for s in sheets {
            let (sin, cos) = (sinf(s.turn), cosf(s.turn)), d = at - SIMD2(s.x * 4 / 3, s.y)
            let p = SIMD2(abs(cos * d.x + sin * d.y) - s.w, abs(cos * d.y - sin * d.x) - s.h)
            let far = hypotf(max(p.x, 0), max(p.y, 0)) + min(max(p.x, p.y), 0)
            let t = min(max((0.13 - far) / 0.26, 0), 1)
            c += (s.ink - c) * (t * t * (3 - 2 * t) * s.much)
        }
        return SIMD4(c, 1)
    }

    /// Light and dark dots, laid over it. The same ones each time.
    private static let grain: CGImage = {
        var dice = SystemDice(state: 7)
        return picture(256, 256) { _, _ in
            let n = dice.next() + dice.next() - 1
            return n > 0 ? SIMD4(1, 1, 1, n * 0.13) : SIMD4(0, 0, 0, -n * 0.2)
        }
    }()

    private struct SystemDice {
        var state: UInt32
        mutating func next() -> Float {
            state = state &* 1664525 &+ 1013904223
            return Float((state ^ state >> 15) & 0xFFFF) / 65535
        }
    }

    /// Each dot as red, green, blue and how much of it.
    private static func picture(_ w: Int, _ h: Int, _ dot: (Int, Int) -> SIMD4<Float>) -> CGImage {
        var bytes = [UInt8]()
        bytes.reserveCapacity(w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = dot(x, y)
                for v in [c.x * c.w, c.y * c.w, c.z * c.w, c.w] { bytes.append(UInt8(min(max(v, 0), 1) * 255 + 0.5)) }
            }
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}
