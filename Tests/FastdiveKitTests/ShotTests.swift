import CoreGraphics
@testable import FastdiveKit
import Foundation
import Testing

@Suite struct ShotTests {
    private let left = CGRect(x: 0, y: 0, width: 1512, height: 982), right = CGRect(x: 1512, y: -200, width: 1920, height: 1080)

    @Test(arguments: [1.0, 2.0, 3.0])
    func aWindowHasAllItsPixels(_ scale: Double) {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600), ring = CGRect(x: 300, y: 200, width: 80, height: 40)
        let cut = Cut(window: window, marks: [ring], on: left, scale: scale)
        #expect(cut.part == window)
        #expect(cut.width == Int(800 * scale) && cut.height == Int(600 * scale))
    }

    @Test(arguments: [1.0, 2.0])
    func placesCountFromTheDisplay(_ scale: Double) {
        let window = CGRect(x: 1712, y: -100, width: 800, height: 600)
        let cut = Cut(window: window, marks: [CGRect(x: 1800, y: 0, width: 50, height: 50)], on: right, scale: scale)
        #expect(cut.part == CGRect(x: 200, y: 100, width: 800, height: 600))
        #expect(cut.width == Int(800 * scale))
    }

    @Test func whatSticksOutALittleStillFits() {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        #expect(Cut(window: window, marks: [CGRect(x: 890, y: 200, width: 30, height: 30)], on: left, scale: 2).part == CGRect(x: 100, y: 50, width: 820, height: 600))
        #expect(Cut(window: window, marks: [CGRect(x: 950, y: 200, width: 100, height: 30)], on: left, scale: 2).part == CGRect(origin: .zero, size: left.size))
    }

    @Test func withoutAWindowItIsTheWholeDisplay() {
        let cut = Cut(window: nil, marks: [CGRect(x: 1600, y: 0, width: 50, height: 50)], on: right, scale: 2)
        #expect(cut.part == CGRect(x: 0, y: 0, width: 1920, height: 1080) && cut.width == 3840 && cut.height == 2160)
        // The window is on another display.
        #expect(Cut(window: CGRect(x: 100, y: 50, width: 800, height: 600), marks: [], on: right, scale: 1).width == 1920)
    }

    @Test func halfPointsStayOnPixels() {
        let cut = Cut(window: CGRect(x: 100.25, y: 50.5, width: 800.5, height: 600.25), marks: [], on: left, scale: 2)
        #expect(cut.part.minX == 100 && cut.part.minY == 50.5 && cut.width == 1602 && cut.height == 1201)
        #expect(cut.part.width * 2 == Double(cut.width) && cut.part.height * 2 == Double(cut.height))
    }

    @Test func aWindowOverTheEdgeIsCutThere() {
        let cut = Cut(window: CGRect(x: 1400, y: 900, width: 800, height: 600), marks: [], on: left, scale: 2)
        #expect(cut.part == CGRect(x: 1400, y: 900, width: 112, height: 82) && cut.width == 224)
    }

    @Test(arguments: [
        ("Budget 2026", "Budget 2026"), ("a/b:c\\d", "a b c d"), ("../../etc/passwd", "etc passwd"), (".hidden", "hidden"), ("two\nlines\t here", "two lines here"), ("\u{202e}gnp.exe", "gnp.exe"),
        ("मेरी किताब", "मेरी किताब"), ("  ", ""), ("...", ""), ("👨‍👩‍👧 Trip", "👨‍👩‍👧 Trip"),
    ])
    func titlesBecomeFileNames(_ title: String, _ name: String) { #expect(FileName.safe(title) == name) }

    @Test func longTitlesAreCut() {
        #expect(FileName.safe(String(repeating: "word ", count: 80)).count <= 60)
        #expect(FileName.safe(String(repeating: "क्षि", count: 200)).utf8.count <= 160)
    }

    @Test func noPictureTakesThePlaceOfAnother() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "shot-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (date, zone) = (Date(timeIntervalSince1970: 1_798_200_000), TimeZone(identifier: "UTC")!)
        let first = FileName.free(for: "Sales: Q4", at: date, in: folder, zone: zone)
        #expect(first.lastPathComponent == "2026-12-25 12.00 Sales Q4.png")
        try Data().write(to: first)
        #expect(FileName.free(for: "Sales: Q4", at: date, in: folder, zone: zone).lastPathComponent == "2026-12-25 12.00 Sales Q4 2.png")
        #expect(FileName.free(for: "", at: date, in: folder, zone: zone).lastPathComponent == "2026-12-25 12.00.png")
    }
}
