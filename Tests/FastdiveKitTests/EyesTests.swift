import CoreGraphics
@testable import FastdiveKit
import Foundation
import Testing

@Suite struct EyesTests {
    private func window(_ app: String, _ title: String, _ pid: pid_t, _ frame: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        [kCGWindowOwnerName as String: app, kCGWindowName as String: title, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
         kCGWindowAlpha as String: alpha, kCGWindowBounds as String: frame.dictionaryRepresentation]
    }

    @Test func displaysCountFromTheLeft() {
        let size = CGSize(width: 1920, height: 1080)
        let all = [(id: CGDirectDisplayID(7), frame: CGRect(origin: .zero, size: size)), (id: 3, frame: CGRect(origin: CGPoint(x: 1920, y: 40), size: size)),
                   (id: 5, frame: CGRect(origin: CGPoint(x: -1920, y: 200), size: size)), (id: 9, frame: CGRect(origin: CGPoint(x: 0, y: -1080), size: size))]
        #expect(Eyes.inOrder(all) == [5, 9, 7, 3])
    }

    /// The picture is 1280 wide at most, so places in it are not yet places on the display.
    @Test func placesInItsPictureBecomePoints() {
        let wide = CGSize(width: 2560, height: 1440)
        #expect(Eyes.points(CGRect(x: 100, y: 50, width: 300, height: 200), on: wide) == CGRect(x: 200, y: 100, width: 600, height: 400))
        #expect(Eyes.points(CGRect(x: 100, y: 50, width: 300, height: 200), on: CGSize(width: 1024, height: 768)) == CGRect(x: 100, y: 50, width: 300, height: 200))
        #expect(Eyes.points(CGRect(x: 1200, y: 600, width: 300, height: 400), on: wide) == CGRect(x: 2400, y: 1200, width: 160, height: 240))
        // Nothing to enlarge, so it is all of it.
        #expect(Eyes.points(CGRect(x: 2000, y: 50, width: 300, height: 200), on: wide) == nil)
        #expect(Eyes.points(CGRect(x: 10, y: 10, width: 2, height: 2), on: wide) == nil)
    }

    /// Only the start of a long text goes to the engine, and an undo has to see a change at its end.
    @Test func aLongTextIsKnownByItsMark() {
        let long = String(repeating: "नमस्ते milk ", count: 200)
        #expect(Eyes.mark(long) == Eyes.mark(long) && Eyes.mark(long) != Eyes.mark(long + "."))
        #expect(Eyes.mark(long).hasPrefix("\(long.unicodeScalars.count).") && Eyes.mark(long + "a") != Eyes.mark(long + "b"))
    }

    /// Claude reads the beginning, and the end tells whether the words have arrived.
    @Test func aLongValueKeepsItsBeginningAndItsEnd() {
        let old = String(repeating: "a", count: 5000), typed = "Bring the drawings."
        #expect(Eyes.ends(of: typed) == typed)
        #expect(Eyes.ends(of: old + typed).hasPrefix("aaaa") && Eyes.ends(of: old + typed).hasSuffix(typed) && Eyes.ends(of: old + typed).count == 601)
    }

    @Test func onlyWindowsThatMayBeSeenAreNamed() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let big = CGRect(x: -1800, y: 100, width: 900, height: 700)
        let list = [
            window("Safari", "Velofy", 10, big), window("1Password", "Vault", 11, big), window("Notes", "Plans", 12, big.offsetBy(dx: 1920, dy: 0)),
            window("Dock", "", 13, big, layer: 20), window("Helper", "", 14, big, alpha: 0), window("Helper", "", 15, CGRect(x: -100, y: 0, width: 20, height: 20)),
            window("Fastdive", "", ProcessInfo.processInfo.processIdentifier, big),
            // Most of it is on this display.
            window("Music", "", 16, CGRect(x: -900, y: 100, width: 1200, height: 700)),
        ]
        let seen = Eyes.windows(list, on: left, hide: ["com.1password.1password"]) { $0 == 11 ? "com.1password.1password" : "co.example.\($0)" }
        #expect(seen == [["app": "Safari", "title": "Velofy"], ["app": "Music", "title": ""]])
    }

    @Test func aDisplayThatIsNotThereTellsNothing() async {
        let eyes = Eyes(), before = eyes.display
        for number in [-1, 0, 99] {
            let sight = await eyes.peek(at: number, app: Eyes.front, hide: [], part: nil)
            #expect(sight.fields.isEmpty && sight.picture == nil)
        }
        #expect(eyes.display == before)
    }
}
