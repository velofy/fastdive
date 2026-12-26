import AppKit
@testable import FastdiveKit
import Testing

/// What "this" and "here" mean. Every app here is only played, so nothing of a real screen is read.
struct FingerTests {
    @Test(arguments: [
        ("make this shorter", ["this"]), ("Put this here.", ["this", "here"]), ("What's that?", ["that"]), ("here's the thing", ["here"]), ("click where my mouse is", ["mouse"]), ("open the last mail", []), ("is it done", []), ("this", ["this"]),
        ("ye kya hai", ["ye"]), ("isko chhota kar do", ["isko"]), ("is button ko dabao yaar", ["is"]), ("यह क्या है", ["यह"]), ("इसे यहाँ रखो", ["इसे", "यहाँ"]), ("एक मेल लिखो", []),
        ("was ist das", ["das"]), ("traduis ça", ["ça"]), ("traduce esto aquí", ["esto", "aquí"]), ("schreib eine längere Mail", []), ("これを短くして", [""]), ("сделай это короче", [""]),
    ])
    func wordsThatPoint(_ text: String, _ words: [String]) { #expect(Finger.words(in: text) == words) }

    /// Overheard words take a selection along only when they can be about it.
    @Test func overheardWordsThatAreAboutIt() {
        for text in ["make this shorter", "translate it to Hindi", "rewrite the paragraph", "isko chhota karo", "इसे छोटा करो", "move the files to the Bin"] { #expect(Finger.refers(text), "\(text)") }
        for text in ["what is the weather tomorrow", "send Paul the invoice", "open Safari", "kal ka mausam kaisa hai"] { #expect(!Finger.refers(text), "\(text)") }
    }

    private func at(_ x: CGFloat, _ y: CGFloat = 0) -> CGPoint { CGPoint(x: x, y: y) }

    /// The words come one by one, and the pointer moves in between.
    @Test func eachWordHasThePlaceOfItsMoment() {
        var finger = Finger()
        for (text, x) in [("move", 10), ("move this", 100), ("Move this over", 200), ("Move this over here", 300), ("Move this over here, please", 400)] as [(String, CGFloat)] { finger.hears(text, at: at(x), in: 7) }
        #expect(finger.places(in: 7).map(\.word) == ["this", "here"] && finger.places(in: 7).map(\.at) == [at(100), at(300)])
        // The recognizer changes its mind about a word, and takes one back.
        finger.hears("Move these over", at: at(500), in: 7)
        #expect(finger.places(in: 7).map(\.word) == ["these"] && finger.places(in: 7).map(\.at) == [at(100)])
        // They went to another app since, so the old place means nothing there.
        #expect(finger.places(in: 8).isEmpty)
        finger.forget()
        #expect(finger.places(in: 7).isEmpty)
    }

    @Test func onePlaceIsToldOnce() {
        var finger = Finger()
        finger.hears("is this the one that is here", at: at(100), in: 7)
        #expect(finger.places(in: 7).map(\.word) == ["this"])
        finger.forget()
        for (i, text) in ["this", "this this", "this this this", "this this this this", "this this this this this"].enumerated() { finger.hears(text, at: at(CGFloat(i) * 100), in: 7) }
        #expect(finger.places(in: 7).count == 4)
    }

    /// Fastdive's own hand has put the pointer there, so nobody points with it until the person moves it.
    @Test func itsOwnHandPointsAtNothing() {
        var finger = Finger()
        finger.left = at(100, 100)
        finger.hears("what is this", at: at(101, 100), in: 7)
        #expect(finger.places(in: 7).isEmpty)
        // The person takes the mouse while they still speak.
        finger.hears("what is this one", at: at(160, 100), in: 7)
        #expect(finger.places(in: 7).map(\.at) == [at(160, 100)])
        finger.forget()
        #expect(finger.left == at(100, 100))
        // A pointer that nobody has touched for a while points at nothing either.
        finger.hears("what is this", at: nil, in: 7)
        #expect(finger.places(in: 7).isEmpty)
    }
}

struct HereTests {
    /// A part of an app that is not there. It keeps what it was asked for.
    private final class Played: Piece, @unchecked Sendable {
        var has: [String: Any]
        var ranges: [String: (Any) -> Any?] = [:]
        var can: Set<String>
        var slow = 0.0
        private(set) var asked: [String] = []

        init(_ has: [String: Any], can: Set<String> = [], children: [Played] = []) {
            (self.has, self.can) = (has, can)
            if !children.isEmpty { self.has[kAXChildrenAttribute] = children }
        }

        func get(_ name: String) -> Any? {
            asked.append(name)
            if slow > 0 { Thread.sleep(forTimeInterval: slow) }
            return has[name]
        }
        func ask(_ name: String, _ of: Any) -> Any? { asked.append(name); return ranges[name]?(of) }
        func can(_ name: String) -> Bool { can.contains(name) }
        func part(_ name: String) -> Played? { get(name) as? Played }
        func parts(_ name: String) -> [Played] { get(name) as? [Played] ?? [] }
    }

    private func range(_ start: Int, _ length: Int) -> AXValue {
        var range = CFRange(location: start, length: length)
        return AXValueCreate(.cfRange, &range)!
    }

    private func read(_ focus: Played, _ bundle: String = "co.example.notes", locked: Bool = false, _ mask: (String) -> String = { $0 }) -> Here.Picked {
        Here.read(Played([kAXFocusedUIElementAttribute: focus]), "Example", bundle, locked: locked, until: Date() + 5, mask)
    }

    private func field(_ text: String, role: String = kAXTextAreaRole, sub: String = "", name: String = "Body", of all: Int = 500) -> Played {
        Played([kAXRoleAttribute: role, kAXSubroleAttribute: sub, kAXTitleAttribute: name, kAXSelectedTextAttribute: text, kAXSelectedTextRangeAttribute: range(3, text.utf16.count), kAXNumberOfCharactersAttribute: all],
               can: [kAXValueAttribute, kAXSelectedTextAttribute])
    }

    @Test func aSelectionInAField() {
        #expect(read(field("Hello\r\nPaul")) == Here.Picked(text: "Hello\nPaul", over: true, rest: true))
        // All of the field is selected.
        #expect(read(field("Mumbai", role: kAXTextFieldRole, of: 6)) == Here.Picked(text: "Mumbai", over: true, rest: false))
        #expect(read(field("")) == Here.Picked() && read(field("  \n ")) == Here.Picked())
        // The person can select in a text that nobody can change.
        let fixed = field("Hello")
        fixed.can = []
        #expect(!read(fixed).over && read(fixed).text == "Hello")
        // Nothing has the focus.
        #expect(Here.read(Played([:]), "", "", locked: false, until: Date() + 1) { $0 } == Here.Picked())
    }

    /// Safari and Chrome tell what is selected on a page by its two ends.
    @Test func aSelectionOnAPage() {
        let page = Played([kAXRoleAttribute: "AXWebArea", "AXSelectedTextMarkerRange": "both ends"], can: [kAXSelectedTextAttribute])
        page.ranges["AXStringForTextMarkerRange"] = { $0 as? String == "both ends" ? "Prices went up" : nil }
        #expect(read(page, "com.apple.Safari") == Here.Picked(text: "Prices went up", over: false, rest: true))
        // A mail that somebody writes is a page too.
        page.can = [kAXValueAttribute]
        #expect(read(page, "com.apple.mail").over)
    }

    @Test func inATerminalNothingIsTypedOver() {
        let picked = read(field("error: no such file"), "com.apple.Terminal")
        #expect(picked.text == "error: no such file" && !picked.over)
    }

    /// Not a letter is even asked for.
    @Test func secretsAreNeverRead() {
        let fields: [(Played, String, Bool)] = [
            (field("hunter2", role: kAXTextFieldRole, sub: "AXSecureTextField"), "com.apple.Safari", false), (field("hunter2", role: kAXTextFieldRole, name: "New password"), "com.apple.Safari", false),
            (field("hunter2"), "com.1password.1password", false), (field("hunter2"), "com.apple.Passwords", false), (field("hunter2"), "com.apple.SecurityAgent", false), (field("hunter2"), "co.example.notes", true),
        ]
        for (field, bundle, locked) in fields {
            #expect(read(field, bundle, locked: locked) == Here.Picked())
            #expect(!field.asked.contains { $0.contains("Selected") || $0 == kAXValueAttribute || $0.contains("String") })
        }
    }

    /// Only the start of a long one comes over from the app.
    @Test func aLongSelectionIsCut() {
        let all = String(repeating: "नमस्ते ", count: 3000)
        let long = field(all, of: 90000)
        long.ranges[kAXStringForRangeParameterizedAttribute] = { value in
            var range = CFRange()
            AXValueGetValue(value as! AXValue, .cfRange, &range)
            return range.location == 3 ? (all as NSString).substring(with: NSRange(location: 0, length: range.length)) : nil
        }
        let picked = read(long)
        #expect(picked.text.unicodeScalars.count == Here.letters && picked.long == all.utf16.count && picked.rest && picked.over)
        #expect(!long.asked.contains(kAXSelectedTextAttribute))
        // An app that knows no ranges gives all of it.
        long.has[kAXSelectedTextRangeAttribute] = nil
        #expect(read(long).text == picked.text && read(long).long == all.unicodeScalars.count)
    }

    /// A key that begins just before the cut is known by its end.
    @Test func whatIsPrivateIsHiddenBeforeTheCut() {
        let text = String(repeating: "a", count: Here.letters - 5) + " KEY-123456789"
        let picked = read(field(text)) { $0.replacingOccurrences(of: "KEY-123456789", with: "••••") }
        #expect(!picked.text.contains("KEY") && picked.text.hasSuffix("a ••••") && picked.long == text.count)
    }

    @Test func filesInFinder() {
        let file = { (name: String) in Played([kAXRoleAttribute: kAXTextFieldRole, kAXValueAttribute: name]) }
        let rows = ["Plan.pdf", "Notes"].map { Played([kAXRoleAttribute: kAXRowRole], children: [Played([kAXRoleAttribute: kAXCellRole], children: [Played([kAXRoleAttribute: kAXImageRole]), file($0)])]) }
        let list = Played([kAXRoleAttribute: kAXOutlineRole, kAXSelectedRowsAttribute: rows])
        #expect(read(list, "com.apple.finder") == Here.Picked(files: ["Plan.pdf", "Notes"], many: 2))
        // Icons say it themselves, and their address has the end of the name that Finder hides. The focus can be inside of the list.
        let icons = Played([kAXRoleAttribute: kAXListRole, kAXSelectedChildrenAttribute: [Played([kAXURLAttribute: URL(fileURLWithPath: "/private/tmp/A b.txt"), kAXTitleAttribute: "A b"])]])
        #expect(read(Played([kAXRoleAttribute: kAXImageRole, kAXParentAttribute: icons]), "com.apple.finder").files == ["A b.txt"])
        // Of many files, only some are named.
        list.has[kAXSelectedRowsAttribute] = (0..<300).map { file("\($0).jpg") }
        let many = read(list, "com.apple.finder")
        #expect(many.files.count == Here.names && many.files.first == "0.jpg" && many.many == 300)
        list.has[kAXSelectedRowsAttribute] = [Played]()
        list.has[kAXParentAttribute] = Played([kAXRoleAttribute: kAXWindowRole, kAXSelectedChildrenAttribute: [file("Window")]])
        #expect(read(list, "com.apple.finder") == Here.Picked())
        // Another app's lists are not files, and a name that is being changed is a text.
        list.has[kAXSelectedRowsAttribute] = rows
        #expect(read(list, "com.apple.mail") == Here.Picked())
        #expect(read(field("Plan", role: kAXTextFieldRole, of: 8), "com.apple.finder") == Here.Picked(text: "Plan", over: true, rest: true))
    }

    /// An app that hangs answers nothing for a second. Nobody waits for that.
    @Test func aBusyAppHoldsNobodyUp() async {
        let slow = field("Hello")
        slow.slow = 0.3
        let app = Played([kAXFocusedUIElementAttribute: slow]), start = Date()
        let picked = await Here.soon { Here.read(app, "", "", locked: false, until: start + 9) { $0 } }
        #expect(picked == nil && Date().timeIntervalSince(start) < 0.25)
        slow.slow = 0
        #expect(await Here.soon { Here.read(app, "", "", locked: false, until: Date() + 9) { $0 } }?.text == "Hello")
    }

    // MARK: Under the pointer

    private func pane(_ pid: pid_t, _ name: String, _ at: CGRect, layer: Int = 0, alpha: Double = 1) -> Here.Pane? {
        Here.Pane([kCGWindowOwnerPID as String: pid, kCGWindowOwnerName as String: name, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha, kCGWindowBounds as String: at.dictionaryRepresentation])
    }

    private func fields(_ x: CGFloat, _ y: CGFloat, narrow: Bool = false) -> [String: Any]? {
        var finger = Finger()
        finger.hears("this", at: CGPoint(x: x, y: y), in: 7)
        let screen = CGRect(x: 1000, y: 0, width: 1000, height: 800)
        let panes = [
            pane(99, "Dock", screen, layer: 20), pane(98, "Glass", screen, alpha: 0), pane(getpid(), "Fastdive", CGRect(x: 1000, y: 0, width: 100, height: 100)), pane(1, "1Password", CGRect(x: 1100, y: 0, width: 100, height: 100)),
            pane(2, "Notification Center", CGRect(x: 1200, y: 0, width: 100, height: 100)), pane(3, "Slack", CGRect(x: 1300, y: 0, width: 100, height: 100)), pane(4, "Open and Save Panel Service (Notes)", CGRect(x: 1400, y: 0, width: 100, height: 100)),
            pane(7, "Notes", CGRect(x: 1000, y: 0, width: 1000, height: 400)), pane(3, "Slack", screen),
        ].compactMap { $0 }
        return Here.fields(finger.places(in: 7), in: (7, "Notes"), panes: panes, on: screen, of: [CGRect(x: 0, y: 0, width: 1000, height: 800), screen], hide: ["com.1password.1password"], narrow: narrow) {
            [1: "com.1password.1password", 2: "com.apple.notificationcenterui", 3: "com.slack", 4: "com.apple.appkit.xpc.openAndSavePanelService"][$0]
        }.first
    }

    /// The window in front may lie under another one, and what no picture shows is not told either.
    @Test func theWindowUnderThePointerCounts() throws {
        let own = try #require(fields(1600, 50))
        #expect(own["x"] as? CGFloat == 600 && own["y"] as? CGFloat == 50 && own["word"] as? String == "this" && own["app"] == nil && own["display"] == nil)
        #expect(fields(1350, 50)?["app"] as? String == "Slack" && fields(1600, 700)?["app"] as? String == "Slack")
        #expect(try #require(fields(1450, 50))["app"] == nil)
        #expect(fields(1050, 50) == nil && fields(1150, 50) == nil && fields(1250, 50) == nil)
        // When the picture has only the app in front, nothing is told of the others.
        #expect(fields(1350, 50, narrow: true) == nil && fields(1600, 700, narrow: true) == nil && fields(1600, 50, narrow: true) != nil)
        // On another display only its number counts, and beside all of them there is nothing.
        #expect(fields(500, 50)?["display"] as? Int == 1 && fields(5000, 50) == nil)
    }
}
