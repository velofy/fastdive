import AppKit
import FastdiveKit

/// A Mac that is only played: windows that know what a click and a key do, and a picture of them.
/// It takes as long for each thing as a real one, and nothing on the screen moves.
@MainActor
final class Played {
    struct Control {
        let id: Int
        var role: String, sub = "", name: String, frame: CGRect, value = "", on = true
        /// What a pop-up offers.
        var choices: [String] = []
    }

    /// The front window of an app.
    struct Window {
        var app: String, title: String
        var controls: [Control] = []
        var menus = ["File", "Edit", "View", "Window", "Help"]
        /// What a click does, beside what every control of its kind does by itself.
        var press: (Control) -> Void = { _ in }
        var open: (Control) -> Void = { _ in }
        /// What keys and menus do, by the name that the step gives them.
        var keys: [String: () -> Void] = [:], items: [String: () -> Void] = [:]
        /// A place that is only a picture, and what a click there does.
        var canvas: (() -> Void)?, touch: (CGPoint) -> Void = { _ in }
    }

    static let size = CGSize(width: 1470, height: 956)
    private(set) var windows: [Window] = []
    private var focus: Int?
    private var last = 0
    /// The controls in the order of the last list.
    private var listed: [Int] = []
    /// Counts scenes, so that nothing of an old one happens in the next.
    private var scene = 0

    /// How long a window needs until it shows what a key or a click did, in seconds.
    private static let shows = 0.02

    func clear() { (windows, focus, listed, scene) = ([], nil, [], scene + 1) }

    /// What the person points at and has selected, as in `FASTDIVE_MEANT='{"text":"…","over":true}'`.
    private let meant = ProcessInfo.processInfo.environment["FASTDIVE_MEANT"].flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]

    func add(_ window: Window) {
        windows.append(window)
        // A selection stands in the first field, with something before and behind it.
        guard let text = meant["text"] as? String, let i = window.controls.firstIndex(where: { ["AXTextField", "AXTextArea"].contains($0.role) }) else { return }
        windows[windows.count - 1].controls[i].value = "Dear team, \(text) Bye."
        focus = window.controls[i].id
    }

    /// A control with a number that it keeps.
    func control(_ role: String, _ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 28, value: String = "", on: Bool = true, choices: [String] = []) -> Control {
        last += 1
        let sub = role == "AXTabButton" ? role : ""
        return Control(id: last, role: sub.isEmpty ? role : "AXRadioButton", sub: sub, name: name, frame: CGRect(x: x, y: y, width: w, height: h), value: value, on: on, choices: choices)
    }

    func text(_ words: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 300) -> Control { control("AXStaticText", words, x, y, w, 20) }

    // What the scenes look at and change

    func control(_ name: String) -> Control? { windows.lazy.flatMap(\.controls).first { $0.name == name } }
    func value(_ name: String) -> String { control(name)?.value ?? "" }
    func texts() -> [String] { windows.flatMap(\.controls).filter { $0.role == "AXStaticText" }.map(\.name) }

    func change(_ name: String, _ how: (inout Control) -> Void) {
        for w in windows.indices { for c in windows[w].controls.indices where windows[w].controls[c].name == name { return how(&windows[w].controls[c]) } }
    }

    func edit(_ app: String, _ how: (inout Window) -> Void) {
        if let i = windows.firstIndex(where: { $0.app == app }) { how(&windows[i]) }
    }

    /// Something that happens by itself a moment later. Things of the same length happen in their order,
    /// as clicks and keys do.
    func later(_ seconds: Double, _ what: @escaping @MainActor () -> Void) {
        let scene = scene
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { if scene == self.scene { what() } } }
    }

    /// Brings the keys to a field.
    func enter(_ name: String) { focus = control(name)?.id }

    // What the engine asks for

    private var front: Window { windows[0] }

    private var fields: [String: Any] { ["app": front.app, "bundle": "co.example." + front.app.lowercased(), "window": front.title, "locked": false] }

    private func named(_ c: Control) -> [String: Any] { ["r": c.role, "s": c.sub, "n": c.name] }

    private func under(_ point: CGPoint) -> Int? { front.controls.lastIndex { $0.frame.contains(point) } }

    func here(_ c: Command) -> [String: Any] {
        var out = fields
        if let at = front.controls.first(where: { $0.id == focus }) { out["focus"] = named(at).merging(["v": at.value]) { $1 } }
        if let node = c.node {
            guard listed.indices.contains(node), let at = front.controls.first(where: { $0.id == listed[node] }) else {
                out["gone"] = true
                return out
            }
            out["rect"] = [at.frame.minX, at.frame.minY, at.frame.width, at.frame.height]
            out["hit"] = named(at)
        } else if let at = c.point.flatMap(under) {
            out["hit"] = named(front.controls[at])
        }
        return out
    }

    func see() -> [String: Any] {
        let menus = front.menus.enumerated().map { i, name -> [String: Any] in ["i": 9000 + i, "r": "AXMenuBarItem", "s": "", "n": name, "x": 90 + i * 60, "y": 0, "w": 50, "h": 30] }
        listed = front.controls.map(\.id)
        return fields.merging(["meant": meant, "w": Self.size.width, "h": Self.size.height, "pw": 1280, "busy": false, "nodes": front.controls.map { c -> [String: Any] in
            ["i": c.id, "r": c.role, "s": c.sub, "n": c.name, "v": c.value, "e": c.on, "f": c.id == focus,
             "x": c.frame.minX, "y": c.frame.minY, "w": c.frame.width, "h": c.frame.height]
        } + menus]) { $1 }
    }

    /// Does the step. The answer is why it did not work, in the words of the real hands.
    func step(_ c: Command) -> String? {
        let at = c.point.flatMap(under)
        switch c.verb {
        case "click", "double_click":
            guard let at, front.controls[at].on else {
                let touch = front.touch
                if let point = c.point { later(Self.shows) { touch(point) } }
                return nil
            }
            press(at, twice: c.verb == "double_click")
        case "choose":
            guard let at, front.controls[at].role == "AXPopUpButton" else { return "no menu opened there. Look at the new screen" }
            let all = front.controls[at].choices
            guard let found = all.first(where: { $0.lowercased() == c.text?.lowercased() }) else { return "there is no \(c.text ?? "") here, only: \(all.joined(separator: ", "))" }
            windows[0].controls[at].value = found
        case "type":
            let click = at.map { front.controls[$0] }.flatMap { ["AXTextField", "AXTextArea"].contains($0.role) ? $0.id : nil }
            later(Self.shows) { [self] in
                focus = click ?? focus
                guard let i = front.controls.firstIndex(where: { $0.id == focus }) else { return }
                // Letters without a place go where the selection is.
                if click == nil, c.replace != true, let text = meant["text"] as? String, front.controls[i].value.contains(text) {
                    return windows[0].controls[i].value = front.controls[i].value.replacingOccurrences(of: text, with: c.text ?? "")
                }
                windows[0].controls[i].value = (c.replace == true ? "" : front.controls[i].value) + (c.text ?? "")
            }
        case "key":
            let held = [(c.cmd, "cmd"), (c.ctrl, "ctrl"), (c.opt, "opt"), (c.shift, "shift")].filter { $0.0 == true }.map(\.1)
            let name = (held + [c.key ?? ""]).joined(separator: "+")
            if name == "tab" {
                later(Self.shows) { [self] in
                    let all = front.controls.filter { ["AXTextField", "AXTextArea"].contains($0.role) }.map(\.id)
                    if !all.isEmpty { focus = all[((all.firstIndex { $0 == focus } ?? -1) + 1) % all.count] }
                }
            } else if let does = front.keys[name] {
                later(Self.shows, does)
            }
        case "menu":
            let path = (c.text ?? "").split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }
            guard path.count > 1 else { return "a menu path looks like File > Save" }
            guard let does = front.items.first(where: { $0.key.lowercased() == path.joined(separator: " > ").lowercased() })?.value else {
                return "there is no \(path.last!.lowercased()) here, only: \(front.menus.contains(path[0]) ? front.items.keys.sorted().map { String($0.split(separator: ">").last!).trimmingCharacters(in: .whitespaces) }.joined(separator: ", ") : front.menus.joined(separator: ", "))"
            }
            later(Self.shows, does)
        case "open_app":
            guard let i = windows.firstIndex(where: { $0.app.lowercased() == c.text?.lowercased() }) else { return "there is no app called \(c.text ?? "") on this Mac" }
            windows.swapAt(0, i)
            focus = nil
        case "open_url": return "this Mac has no connection to the internet"
        default: break
        }
        return nil
    }

    private func press(_ at: Int, twice: Bool) {
        let c = front.controls[at], (does, opens) = (front.press, front.open)
        later(Self.shows) { [self] in
            if ["AXTextField", "AXTextArea"].contains(c.role) { focus = c.id }
            guard let i = front.controls.firstIndex(where: { $0.id == c.id }) else { return }
            if c.role == "AXCheckBox" { windows[0].controls[i].value = c.value == "on" ? "off" : "on" }
            if c.role == "AXRadioButton" { for k in front.controls.indices where front.controls[k].role == c.role { windows[0].controls[k].value = k == i ? "on" : "off" } }
            does(windows[0].controls[i])
            if twice { opens(c) }
        }
    }

    /// How long the real hands take for it, in seconds.
    func time(_ c: Command, from: CGPoint) -> Double {
        let glide = c.point.map { Glide(from: from, to: $0).seconds + 0.026 } ?? 0
        return switch c.verb {
        case "type": glide + 0.06 + Double((c.text ?? "").count / 18 + 1) * 0.005
        case "choose": glide + 0.25
        case "wait": min(max(c.amount ?? 1, 0.1), 5)
        case "key": 0.012
        case "open_app": 0.3
        default: glide
        }
    }

    // MARK: The picture

    private static let words = { (size: CGFloat, grey: CGFloat) in [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(white: grey, alpha: 1)] as [NSAttributedString.Key: Any] }

    /// What lies behind the window: a desk full of other work, so that the picture is as large as that of a real screen.
    private static let desk: CGImage = draw {
        for i in 0..<48 {
            NSColor(hue: 0.52 + CGFloat(i) * 0.002, saturation: 0.35, brightness: 0.55 + CGFloat(i % 7) * 0.03, alpha: 1).setFill()
            CGRect(x: 0, y: CGFloat(i) * 20, width: size.width, height: 20).fill()
        }
        let lines = ["The meeting moved to the small room on the second floor.", "Please bring the numbers of last month, and a pen.", "Trains run every twenty minutes until ten in the evening.", "The garden needs water twice a week when it is this dry."]
        for (n, x) in [CGFloat(24), 900].enumerated() {
            NSColor.white.setFill()
            CGRect(x: x, y: 70, width: 546, height: 850).fill()
            for row in 0..<44 { (lines[(row * 3 + n) % 4] + " " + lines[(row + n) % 4] as NSString).draw(in: CGRect(x: x + 14, y: 84 + CGFloat(row) * 19, width: 518, height: 18), withAttributes: words(12, 0.25)) }
        }
    }

    private static func draw(_ what: () -> Void) -> CGImage {
        let scale = 1280 / size.width
        let c = CGContext(data: nil, width: 1280, height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(c.height))
        c.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        what()
        NSGraphicsContext.current = nil
        return c.makeImage()!
    }

    func picture() -> Data {
        let desk = Self.desk
        let image = Self.draw {
            NSImage(cgImage: desk, size: Self.size).draw(in: CGRect(origin: .zero, size: Self.size), from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            NSColor(white: 0.94, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: Self.size.width, height: 30).fill()
            for (i, name) in front.menus.enumerated() { (name as NSString).draw(at: CGPoint(x: 93 + i * 60, y: 6), withAttributes: Self.words(14, 0)) }
            NSColor.white.setFill()
            CGRect(x: 400, y: 200, width: 700, height: 500).fill()
            (front.title as NSString).draw(at: CGPoint(x: 700, y: 206), withAttributes: Self.words(14, 0.3))
            front.canvas?()
            for c in front.controls { paint(c) }
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.45])!
    }

    private func paint(_ c: Control) {
        let named = ["AXTextField", "AXTextArea", "AXPopUpButton"].contains(c.role)
        (c.id == focus ? NSColor.systemBlue : NSColor(white: 0.6, alpha: 1)).setStroke()
        if c.role == "AXCheckBox" { NSBezierPath(rect: CGRect(x: c.frame.minX, y: c.frame.minY + 4, width: 14, height: 14)).stroke() }
        else if named || c.role == "AXButton" || c.sub == "AXTabButton" { NSBezierPath(rect: c.frame).stroke() }
        if c.sub == "AXTabButton", c.value == "on" {
            NSColor(white: 0.85, alpha: 1).setFill()
            c.frame.fill()
        }
        let words = Self.words(15, c.on ? 0 : 0.7)
        if named { (c.name as NSString).draw(at: CGPoint(x: c.frame.minX - 100, y: c.frame.minY + 4), withAttributes: words) }
        let text = named ? c.value : c.role == "AXCheckBox" ? (c.value == "on" ? "x  " : "    ") + c.name : c.name
        (text as NSString).draw(at: CGPoint(x: c.frame.minX + 3, y: c.frame.minY + 4), withAttributes: words)
    }
}
