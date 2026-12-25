import AppKit
@testable import FastdiveKit
import Foundation
import Testing

/// A small app with a dialog that nobody sees: off the screen, clear, and never in front.
private final class Stand {
    private let app = Process()
    private let (input, output) = (Pipe(), Pipe())
    private static let path = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../.build/debug/fastdive-probe").standardizedFileURL
    static var works: Bool { Rights.hands && FileManager.default.isExecutableFile(atPath: path.path) }

    var pid: pid_t { app.processIdentifier }

    init(_ kind: String) throws {
        app.executableURL = Self.path
        app.arguments = ["dialog", kind]
        (app.standardInput, app.standardOutput) = (input, output)
        try app.run()
        #expect(line() == "open")
    }

    func say(_ text: String) { input.fileHandleForWriting.write(Data((text + "\n").utf8)) }

    /// The next line that it prints.
    func line() -> String {
        var all = Data()
        while let byte = try? output.fileHandleForReading.read(upToCount: 1), !byte.isEmpty {
            if byte[0] == 10 { break }
            all += byte
        }
        return String(decoding: all, as: UTF8.self)
    }

    /// Its dialog, as soon as it is there.
    func dialog(_ fits: (Dialog) -> Bool = { _ in true }) async -> Dialog? {
        for _ in 0..<40 {
            if let d = Dialog(front: pid), fits(d) { return d }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// A button on its page, as soon as the page tells about itself. The focus would lead there, but
    /// only an app in front has one.
    func button(_ name: String) async -> AXUIElement? {
        func find(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if AX.text(e, kAXRoleAttribute) == kAXButtonRole, AX.name(e) == name { return e }
            return depth > 15 ? nil : AX.elements(e, kAXChildrenAttribute).lazy.compactMap { find($0, depth + 1) }.first
        }
        for _ in 0..<60 {
            if let window = AX.window(of: AX.app(pid)), let e = find(window, 0) { return e }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    deinit { app.terminate() }
}

/// What macOS really says about the dialogs of an app. This needs the right for accessibility.
@Suite(.serialized, .enabled(if: Stand.works))
struct DialogTests {
    @Test func anAlertIsReadAndPressed() async throws {
        let app = try Stand("alert")
        let d = try #require(await app.dialog())
        #expect(d.asks && d.text == "Delete “Milk”? This cannot be undone." && Set(d.names) == ["Delete", "Cancel"])
        let choice = try #require(Choice(app: "com.example.stand", text: d.text, names: d.names))
        #expect(d.names[choice.yes] == "Delete" && choice.no.map { d.names[$0] } == "Cancel" && choice.grave)
        #expect(Dialog(front: app.pid)?.isSame(d) == true)
        #expect(d.press(choice.yes))
        #expect(app.line() == "Delete")
        #expect(await app.dialog() == nil)
    }

    @Test func anotherDialogIsNotTheSame() async throws {
        let app = try Stand("alert")
        let d = try #require(await app.dialog())
        app.say("again")
        #expect(app.line() == "closed")
        let other = try #require(await app.dialog { $0.text.contains("Bread") })
        #expect(!other.isSame(d))
    }

    @Test(arguments: ["secret", "form", "files"])
    func theseAreNoQuestions(_ kind: String) async throws {
        let app = try Stand(kind)
        let d = await app.dialog()
        #expect(d?.asks != true)
    }

    @Test func aWindowIsNoDialog() throws {
        let app = try Stand("window")
        #expect(Dialog(front: app.pid) == nil)
    }

    @Test func aPageCanHaveOne() async throws {
        let app = try Stand("page")
        let d = try #require(await app.button("Cancel").flatMap { Dialog(around: $0) })
        #expect(d.asks && d.text.contains("You will be charged 499 rupees.") && d.names == ["Cancel", "Confirm"])
        let choice = try #require(Choice(app: "com.example.stand", text: d.text, names: d.names))
        #expect(choice.grave && d.press(choice.yes))
        #expect(app.line() == "Confirm")
    }

    @Test func aPageTellsItsSite() async throws {
        let app = try Stand("site")
        let button = try #require(await app.button("Buy")), ad = try #require(await app.button("Ad"))
        #expect(Dialog(around: button) == nil)
        let running = try #require(NSRunningApplication(processIdentifier: app.pid))
        #expect(Site.shown(by: app.pid, around: nil) == "shop.example" && Site.shown(by: app.pid, around: button) == "shop.example")
        // A frame of another site counts as the page that it is on.
        #expect(Site.shown(by: app.pid, around: ad) == "shop.example")
        // This app is no browser, so it has no site.
        #expect(Site.name(of: running) == nil)
        #expect(Dialog(front: app.pid) == nil)
    }

    @MainActor @Test func itStirsWhenADialogComesUp() async throws {
        let app = try Stand("alert")
        _ = await app.dialog()
        let stir = Stir()
        var times = 0
        stir.onStir = { times += 1 }
        stir.follow(app.pid)
        try await Task.sleep(for: .seconds(0.3))
        #expect(times == 0)
        app.say("again")
        for _ in 0..<40 where times == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(times > 0)
        stir.follow(nil)
        try await Task.sleep(for: .seconds(0.3))
        times = 0
        app.say("again")
        try await Task.sleep(for: .seconds(0.5))
        #expect(times == 0)
    }

    /// The engine hears what the dialog around a button says.
    @Test func eyesTellWhatADialogSays() async throws {
        let app = try Stand("alert")
        _ = await app.dialog()
        let eyes = Eyes(), running = try #require(NSRunningApplication(processIdentifier: app.pid))
        // Return presses the default button, wherever the pointer is.
        let here = eyes.here(app: running, node: nil, point: nil)
        #expect((here["enter"] as? [String: Any])?["n"] as? String == "Delete")
        #expect(here["dialog"] as? String == "Delete “Milk”? This cannot be undone." && here["asks"] as? Bool == true)
    }
}
