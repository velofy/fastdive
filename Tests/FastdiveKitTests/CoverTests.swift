import AppKit
import ScreenCaptureKit
import Testing
@testable import FastdiveKit

/// What stays out of a picture. The pictures are made here, so nothing of a real screen is in them.
struct CoverTests {
    /// Every pixel has a colour of its own, never black, so that nothing can pass for paint.
    private func image(_ size: CGSize, _ scale: CGFloat) -> CGImage {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { (bytes[(y * w + x) * 4], bytes[(y * w + x) * 4 + 1], bytes[(y * w + x) * 4 + 2]) = (UInt8(40 + x % 200), UInt8(40 + y % 200), 200) } }
        return picture(&bytes, w, h, .noneSkipLast)
    }

    private func picture(_ bytes: inout [UInt8], _ w: Int, _ h: Int, _ alpha: CGImageAlphaInfo) -> CGImage {
        CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private func bytes(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        out.withUnsafeMutableBytes { to in
            let c = CGContext(data: to.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return out
    }

    struct Case: CustomTestStringConvertible {
        var display = CGPoint.zero
        var part: CGRect?
        var scale: CGFloat = 1
        var testDescription: String { "display at \(display), \(part.map { "part \($0)" } ?? "all of it"), \(scale)x" }
    }

    /// Every pixel is right: black where the field is, and as it was everywhere else.
    @Test(arguments: [
        Case(), Case(scale: 2), Case(scale: 1280.0 / 1512), Case(display: CGPoint(x: -400, y: 120)), Case(display: CGPoint(x: 1512, y: -300), scale: 2),
        Case(part: CGRect(x: 90, y: 70, width: 120, height: 80), scale: 2), Case(part: CGRect(x: 100.5, y: 84.25, width: 60, height: 33), scale: 1.7),
        Case(display: CGPoint(x: -400, y: 120), part: CGRect(x: 90, y: 70, width: 200, height: 80), scale: 2),
    ])
    func theFieldIsBlackAndNothingElse(_ c: Case) throws {
        let screen = CGRect(origin: c.display, size: CGSize(width: 400, height: 300))
        let area = (c.part ?? CGRect(origin: .zero, size: screen.size)).offsetBy(dx: screen.minX, dy: screen.minY)
        let field = CGRect(x: screen.minX + 110, y: screen.minY + 90, width: 130, height: 22)
        let before = image(area.size, c.scale)
        let after = try #require(Cover.paint(before, of: area, over: [field]))
        #expect(after.width == before.width && after.height == before.height)
        let (old, new) = (bytes(before), bytes(after))
        // Down to the last pixel, the image is what `area` shows.
        let across = area.width / CGFloat(before.width), down = area.height / CGFloat(before.height)
        let (inner, outer) = (field.insetBy(dx: -Cover.margin, dy: -Cover.margin), field.insetBy(dx: -Cover.margin - across, dy: -Cover.margin - down))
        var wrong = 0, black = 0
        for y in 0..<before.height {
            for x in 0..<before.width {
                let i = (y * before.width + x) * 4
                let place = CGRect(x: area.minX + CGFloat(x) * across, y: area.minY + CGFloat(y) * down, width: across, height: down)
                let isBlack = new[i] == 0 && new[i + 1] == 0 && new[i + 2] == 0
                if isBlack { black += 1 }
                let overlap = place.intersection(inner)
                let covered = !overlap.isNull && overlap.width > across * 0.001 && overlap.height > down * 0.001
                if covered ? !isBlack : !outer.contains(place) && new[i..<i + 3] != old[i..<i + 3] { wrong += 1 }
            }
        }
        #expect(wrong == 0 && black > 0)
    }

    @Test func aFieldOutsideOfThePartChangesNothing() throws {
        let area = CGRect(x: 1600, y: 40, width: 100, height: 60), before = image(area.size, 2)
        let after = try #require(Cover.paint(before, of: area, over: [CGRect(x: 100, y: 40, width: 80, height: 20), CGRect(x: 1600, y: 140, width: 80, height: 20), .null, .infinite]))
        #expect(bytes(after) == bytes(before))
    }

    /// It is black in what goes out too, not only before it is made smaller for the way.
    @Test func thePaintIsSolidInTheFileThatIsSent() throws {
        let area = CGRect(x: 0, y: 0, width: 400, height: 300), field = CGRect(x: 100, y: 100, width: 150, height: 24)
        let data = try #require(Cover.paint(image(area.size, 2), of: area, over: [field]).flatMap(Eyes.jpeg))
        let sent = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let new = bytes(sent)
        var most: UInt8 = 0
        for y in 200..<248 { for x in 200..<500 { most = max(most, new[(y * sent.width + x) * 4], new[(y * sent.width + x) * 4 + 1], new[(y * sent.width + x) * 4 + 2]) } }
        #expect(most < 12)
    }

    @Test func whatIsLeftOutIsGrey() throws {
        var clear = [UInt8](repeating: 0, count: 10 * 10 * 4)
        let new = bytes(try #require(Cover.paint(picture(&clear, 10, 10, .premultipliedLast), of: CGRect(x: 0, y: 0, width: 10, height: 10), over: [])))
        #expect(stride(from: 0, to: new.count, by: 4).allSatisfy { abs(Int(new[$0]) - 128) < 3 && new[$0] == new[$0 + 1] && new[$0] == new[$0 + 2] })
    }

    @Test(arguments: [
        ("AXTextField", "AXSecureTextField", ""), ("AXSecureTextField", "", ""), ("AXTextField", "", "Password"), ("AXTextField", "", "Confirm new password"), ("AXTextField", "AXUnknown", "Wi-Fi Password"),
        ("AXTextField", "", "Mot de passe"), ("AXTextField", "", "पासवर्ड"),
    ])
    func passwordsAreKnown(_ role: String, _ sub: String, _ name: String) { #expect(Cover.sub(role, sub, name) == Cover.secret) }

    @Test(arguments: [
        ("AXTextField", "", "Name"), ("AXTextField", "AXSearchField", "Search passwords"), ("AXTextField", "", "Email for password reset"), ("AXButton", "", "Show password"), ("AXLink", "", "Forgot password?"),
        ("AXTextArea", "", "Password"), ("AXTextField", "", "Tell us in a few words why you need a new password"), ("AXStaticText", "", "Password"),
    ])
    func otherFieldsAreNot(_ role: String, _ sub: String, _ name: String) { #expect(Cover.sub(role, sub, name) == sub) }

    @Test func whatPopsUpIsLeftOut() {
        #expect(["com.apple.notificationcenterui", "com.apple.facetime.NotificationViewBridgeService", "com.apple.FaceTime.FTConversationService", "com.apple.Sharing.AirDropUI", "com.apple.campo"].allSatisfy(Cover.popsUp))
        // The apps themselves are work like any other, and a question of macOS has to be seen.
        #expect(!["com.apple.FaceTime", "com.apple.mobilephone", "com.apple.Notes", "com.apple.UserNotificationCenter", "com.apple.dock", ""].contains(where: Cover.popsUp))
    }

    @Test func aFilePanelBelongsToItsApp() {
        let app = (pid: pid_t(7), name: "Safari")
        #expect(Cover.belongs("com.apple.Safari", "Safari", 7, to: app) && Cover.belongs("com.apple.appkit.xpc.openAndSavePanelService", "Open and Save Panel Service (Safari)", 9, to: app))
        #expect(!Cover.belongs("com.apple.appkit.xpc.openAndSavePanelService", "Open and Save Panel Service (Notes)", 9, to: app))
        #expect(!Cover.belongs("com.evil.app", "Panel (Safari)", 9, to: app) && !Cover.belongs("com.apple.appkit.xpc.x", "Panel ()", 9, to: (pid: 7, name: "")))
    }
}

struct LimitTests {
    @Test func nobodyWaitsForAPictureThatNeverComes() async {
        let start = Date()
        let none: Int? = await Eyes.within(0.1) { await withUnsafeContinuation { (_: UnsafeContinuation<Int?, Never>) in } }
        #expect(none == nil && Date().timeIntervalSince(start) < 5)
        #expect(await Eyes.within(5) { 7 } == 7)
        #expect(await Eyes.within(5) { nil as Int? } == nil)
    }
}
