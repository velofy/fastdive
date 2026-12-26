import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Reads the front window, and takes the picture that goes with it. Nothing is written to disk.
public final class Eyes: @unchecked Sendable {
    public struct Sight: @unchecked Sendable {
        public var fields: [String: Any]
        public var picture: Data?
    }

    /// The longest side of a picture, and its JPEG quality. A full page of text stays readable, and
    /// the picture stays near 200 KB: a larger one is still on its way when Claude could have begun.
    private static let longest: CGFloat = 1280
    private static let quality = 0.45
    private static let mostNodes = 900
    private static let mostSeconds = 0.22

    private let lock = NSLock()
    /// The controls of the last list. The engine names them by their place in it.
    private var nodes: [AXUIElement] = []
    /// The numbers that controls keep while they exist.
    private var numbers: [Cover.Control: Int] = [:]
    private var frame = CGDisplayBounds(CGMainDisplayID())
    private var woken: Set<pid_t> = []
    /// What can be photographed, and the apps that were known then.
    private var content: (SCShareableContent, Date, Set<pid_t>)?
    /// The password fields of the last picture.
    private var secrets: Set<Cover.Control> = []
    private var alone = false
    /// Hides what looks like a password or a key in a text that is selected.
    public var mask: @Sendable (String) -> String = { $0 }
    /// What a look found, and the display and the controls that the engine then means.
    private struct Look: @unchecked Sendable {
        var sight: Sight
        var frame: CGRect?
        var nodes: [AXUIElement] = []
        var seen: Seen?
        /// What the person has selected.
        var picked = Here.Picked()
    }
    private var last: Seen?
    private var looks = 0
    /// Counts looks as they are asked for, and the newest one that has come back.
    private var asked = 0, newest = 0
    /// What the last list was about, for the drawings that lie on it.
    public var seen: Seen? { lock.withLock { last } }
    /// A look that began before anybody asked for it.
    private var early: (app: pid_t, hide: [String], at: Date, look: Task<Look, Never>)?
    /// An early look counts for this many seconds.
    private static let fresh = 0.6

    public init() {}

    /// The display that the last list came from, in the coordinates of events.
    public var display: CGRect { lock.withLock { frame } }

    /// The app that the person works in. Fastdive's own panels never become it.
    @MainActor
    public static var front: NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication
    }

    /// A picture shows only the windows of the app in front, and all else is grey.
    public var narrow: Bool {
        get { lock.withLock { alone } }
        set { lock.withLock { alone = newValue } }
    }

    /// Browsers and Electron apps describe their pages only when someone asks them to.
    public func wake(_ app: NSRunningApplication?) {
        guard let app, lock.withLock({ woken.insert(app.processIdentifier).inserted }) else { return }
        let element = AX.app(app.processIdentifier)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let chromium = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser", "com.vivaldi.Vivaldi", "com.operasoftware"]
        if let id = app.bundleIdentifier, chromium.contains(where: id.hasPrefix) {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// Gets ready while the person still types or speaks.
    public func prepare() async { _ = await shareable() }

    /// Looks already, because a request is about to come. `see` takes this look if it comes soon.
    /// Until then it changes nothing: the engine may still work with the controls of the last list.
    public func glance(app: NSRunningApplication?, hide: [String]) {
        guard let app else { return }
        let at = Date()
        lock.withLock {
            early = (app.processIdentifier, hide, at, Task.detached(priority: .userInitiated) { [self] in await look(app, hide, nil, here: true) })
        }
        // Nobody asked after all, so nobody keeps it.
        Task {
            try? await Task.sleep(for: .seconds(2))
            lock.withLock { if early?.at == at { early = nil } }
        }
    }

    /// `points` are for a new request of somebody at the Mac: where they pointed. Then it also tells what they have selected.
    /// `bare` is only the list, without a picture.
    public func see(app: NSRunningApplication?, settle: Int = 0, hide: [String] = [], part: CGRect? = nil, points: [Finger.Point]? = nil, bare: Bool = false) async -> Sight {
        let mine = lock.withLock {
            asked += 1
            return asked
        }
        if settle > 0 { try? await Task.sleep(for: .milliseconds(settle)) }
        guard let app else { return Sight(fields: ["app": "", "nodes": []]) }
        // A look at the list alone happens between others. The one that was made early is not for it.
        let start = Date(), early = bare ? nil : lock.withLock {
            defer { self.early = nil }
            return self.early
        }
        let fits = early.map { settle == 0 && part == nil && $0.app == app.processIdentifier && $0.hide == hide && Date().timeIntervalSince($0.at) < Self.fresh } ?? false
        async let panes = points?.isEmpty == false ? Here.Pane.all() : []
        var look = if fits, let early { await early.look.value } else { await look(app, hide, part, here: points != nil, bare) }
        if let points, let frame = look.frame {
            let under = Here.fields(points, in: (app.processIdentifier, app.localizedName ?? ""), panes: await panes, on: frame, of: Self.displays().map(CGDisplayBounds), hide: hide, narrow: narrow) {
                NSRunningApplication(processIdentifier: $0)?.bundleIdentifier
            }
            look.sight.fields["meant"] = look.picked.fields.merging(["points": under]) { $1 }
        }
        look.sight.fields["took"] = Int(Date().timeIntervalSince(start) * 1000)
        lock.withLock {
            // A look that nobody waits for any more can end after the one that counts.
            guard mine > newest else { return }
            newest = mine
            frame = look.frame ?? frame
            nodes = look.nodes
            looks += 1
            last = look.seen
            last?.look = looks
        }
        return look.sight
    }

    private func look(_ app: NSRunningApplication, _ hide: [String], _ part: CGRect?, here: Bool, _ bare: Bool = false) async -> Look {
        wake(app)
        let id = app.bundleIdentifier ?? ""
        if hide.contains(id) {
            let size = display.size
            let place = Self.place(of: Self.screen(under: AX.window(of: AX.app(app.processIdentifier)).flatMap(AX.frame)))
            return Look(sight: Sight(fields: ["app": app.localizedName ?? "", "bundle": id, "w": size.width, "h": size.height].merging(place) { $1 }))
        }
        let element = AX.app(app.processIdentifier)
        let window = AX.window(of: element)
        let screen = Self.screen(under: window.flatMap(AX.frame))
        let frame = CGDisplayBounds(screen)

        // It has given up before the picture is there, so nobody waits for it.
        async let picked = here ? Here.read(app, mask) : Here.Picked()
        let list = Task.detached(priority: .userInitiated) { [self] in read(element, window, on: frame, bare) }
        let shot = bare ? nil : await photograph(screen, of: app, beside: window, hide: hide, part: part) { await list.value.secrets }
        var (fields, found, _) = await list.value
        fields["app"] = app.localizedName ?? ""
        fields["bundle"] = id
        fields["pw"] = shot?.width ?? 0
        fields["locked"] = IsSecureEventInputEnabled()
        fields.merge(Self.place(of: screen)) { $1 }
        fields["tail"] = Self.tail(of: element, id)
        fields["narrow"] = narrow
        let anchors = found.map { Anchor(thing: Thing($0.element), role: $0.role, name: $0.name, frame: $0.frame) }
        let seen = Seen(look: 0, pid: app.processIdentifier, window: window.map(Thing.init), title: fields["window"] as? String ?? "", spots: anchors)
        return Look(sight: Sight(fields: fields, picture: shot?.data), frame: frame, nodes: found.map(\.element), seen: seen, picked: await picked)
    }

    // MARK: The list

    private static let wanted = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, "AXPlaceholderValue", kAXHelpAttribute, "AXVisibleRows",
        "AXVisibleChildren", kAXChildrenAttribute, "AXLoaded",
    ] as CFArray

    private struct Node {
        var element: AXUIElement
        var role: String
        var sub: String
        var name: String
        var value: String
        /// Tells a long value from any other, because `value` is only a part of it.
        var all: String
        var frame: CGRect
        var enabled: Bool
        var focused: Bool
        var gone = false
    }

    private func read(_ app: AXUIElement, _ window: AXUIElement?, on display: CGRect, _ bare: Bool) -> (fields: [String: Any], nodes: [Node], secrets: Cover.Places) {
        var found: [Node] = []
        var visits = 0
        var busy = false
        // The dialog in front of the rest is the last one.
        var box = window.flatMap { Dialog.isBox($0) ? AX.frame($0) : nil }
        let deadline = Date().addingTimeInterval(Self.mostSeconds)

        func walk(_ element: AXUIElement, _ clip: CGRect, _ depth: Int) {
            guard visits < Self.mostNodes, depth < 60, Date() < deadline else { return }
            visits += 1
            let v = AX.many(element, Self.wanted)
            guard v.count == 15 else { return }
            let role = v[0] as? String ?? ""
            var sub = v[1] as? String ?? ""
            var frame = CGRect.null
            if let p = AX.point(v[5]), let s = AX.size(v[6]) { frame = CGRect(origin: p, size: s) }
            let sized = !frame.isNull && frame.width > 0 && frame.height > 0
            if sized && !frame.intersects(clip) { return }
            if depth > 0, sized, Dialog.isBox(role, sub, modal: false) { box = frame }
            if role == "AXWebArea", let loaded = v[14] as? Bool, !loaded { busy = true }

            let text = { (i: Int) in (v[i] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            let whole = text(4)
            var value = Self.ends(of: whole)
            var all = value == whole ? "" : Self.mark(whole)
            if role == kAXCheckBoxRole || role == kAXRadioButtonRole { value = (v[4] as? Int ?? 0) == 0 ? "off" : "on" }
            var name = text(2).isEmpty ? text(3) : text(2)
            if role == kAXStaticTextRole || role == "AXHeading" { (name, value) = (name.isEmpty ? value : name, "") }
            if name.isEmpty { name = text(9).isEmpty ? text(10) : text(9) }
            sub = Cover.sub(role, sub, name)
            if sub == Cover.secret { value = "" }
            if value.isEmpty { all = "" }

            let place = found.count
            if sized {
                found.append(Node(element: element, role: role, sub: sub, name: name, value: value, all: all, frame: frame,
                                  enabled: v[7] as? Bool ?? true, focused: v[8] as? Bool ?? false))
            }
            // Long tables and lists say which of their rows can be seen.
            let rows = v[11] as? [AXUIElement] ?? v[12] as? [AXUIElement] ?? v[13] as? [AXUIElement] ?? []
            let inner = sized && [kAXScrollAreaRole, "AXWebArea", kAXWindowRole].contains(role) ? clip.intersection(frame) : clip
            if role != kAXMenuBarItemRole { rows.forEach { walk($0, inner, depth + 1) } }

            // A row, link or button without a name is called by the words inside it.
            if sized, [kAXRowRole, kAXCellRole, "AXLink", kAXButtonRole].contains(role), found[place].name.isEmpty {
                var words: [String] = []
                for i in found.indices.dropFirst(place + 1) where !found[i].gone && !found[i].focused {
                    let isText = [kAXStaticTextRole, "AXHeading"].contains(found[i].role)
                    let isLabel = role == kAXRowRole && found[i].role == kAXTextFieldRole
                    guard isText || isLabel else { continue }
                    let word = found[i].name.isEmpty ? found[i].value : found[i].name
                    if !word.isEmpty, words.count < 6 { words.append(word) }
                    found[i].gone = true
                }
                found[place].name = words.joined(separator: " ")
            }
        }

        if let window { walk(window, display, 0) }
        // The menu bar, and the menu that hangs open from it.
        if let bar = AX.element(app, kAXMenuBarAttribute) {
            for item in AX.elements(bar, kAXChildrenAttribute).dropFirst() {
                if AX.get(item, kAXSelectedAttribute) as? Bool == true {
                    found.removeAll()
                    AX.elements(item, kAXChildrenAttribute).forEach { walk($0, display, 0) }
                }
                walk(item, display, 0)
            }
        }
        // A menu that hangs open anywhere else belongs to the app itself.
        for child in AX.elements(app, kAXChildrenAttribute) where AX.text(child, kAXRoleAttribute) == kAXMenuRole {
            walk(child, display, 0)
        }

        var secrets = Cover.Places()
        for node in found where node.sub == Cover.secret { secrets[Cover.Control(element: node.element)] = node.frame }
        // The list ends early in a long window. Its passwords may come after that.
        let cut = visits >= Self.mostNodes || Date() >= deadline
        if let window, cut { secrets.merge(Cover.secrets(in: window, clip: display, until: Date() + 0.08)) { $1 } }
        found.removeAll(where: \.gone)
        let ids = lock.withLock {
            // Claude may still use the numbers of the last whole look.
            if numbers.count > 3000, !bare { numbers = [:] }
            return found.map { node in
                let control = Cover.Control(element: node.element)
                if numbers[control] == nil { numbers[control] = numbers.count + 1 }
                return numbers[control]!
            }
        }
        var fields: [String: Any] = [
            "window": window.map { AX.text($0, kAXTitleAttribute) } ?? "",
            "w": display.width, "h": display.height, "busy": busy, "cut": cut,
            "nodes": zip(ids, found).map { id, n -> [String: Any] in
                ["i": id, "r": n.role, "s": n.sub, "n": n.name, "v": n.value, "all": n.all, "e": n.enabled, "f": n.focused,
                 "x": n.frame.minX - display.minX, "y": n.frame.minY - display.minY, "w": n.frame.width, "h": n.frame.height]
            },
        ]
        if let box { fields["box"] = [box.minX - display.minX, box.minY - display.minY, box.width, box.height] }
        return (fields, found, secrets)
    }

    /// The length of a text, and a number that another text hardly has. It means nothing after this run of the app.
    static func mark(_ text: String) -> String { "\(text.unicodeScalars.count).\(text.hashValue)" }

    /// A long value without its middle. What somebody just typed is mostly at the end.
    static func ends(of value: String) -> String { value.count > 600 ? value.prefix(200) + "…" + value.suffix(400) : value }

    // MARK: Right now

    /// What is in front at this moment, for the engine's rules. It takes a few milliseconds.
    /// `end` is where a drag is let go, and `site` asks for the site in a browser too.
    public func here(app: NSRunningApplication?, node: Int?, point: CGPoint?, end: End? = nil, site: Bool = false) -> [String: Any] {
        guard let app else { return ["app": "", "bundle": ""] }
        let element = AX.app(app.processIdentifier)
        let display = display, window = AX.window(of: element)
        var out: [String: Any] = [
            "app": app.localizedName ?? "", "bundle": app.bundleIdentifier ?? "",
            "window": window.map { AX.text($0, kAXTitleAttribute) } ?? "",
            "locked": IsSecureEventInputEnabled(),
        ]
        let focus = AX.element(element, kAXFocusedUIElementAttribute)
        if let focus {
            var field = Self.named(focus)
            if field["s"] as? String != Cover.secret { field["v"] = Self.ends(of: AX.text(focus, kAXValueAttribute)) }
            out["focus"] = field
        }
        out["tail"] = Self.tail(of: element, app.bundleIdentifier ?? "")
        // The button that the step presses, by a click or by a key.
        var pressed: AXUIElement?
        // Return presses this button of a dialog, or of a sheet on the window.
        let dialog = focus.flatMap { AX.element($0, kAXTopLevelUIElementAttribute) } ?? window
        if let enter = dialog.flatMap({ AX.element($0, kAXDefaultButtonAttribute) }) {
            out["enter"] = Self.named(enter)
            pressed = enter
        }
        if let focus, AX.text(focus, kAXRoleAttribute) == kAXButtonRole { pressed = focus }
        var spot = point.map { CGPoint(x: $0.x + display.minX, y: $0.y + display.minY) }
        let target = node.flatMap { node in lock.withLock { nodes.indices.contains(node) ? nodes[node] : nil } }
        if let target {
            if let f = AX.frame(target), f.width > 0, f.height > 0 {
                out["rect"] = [f.minX - display.minX, f.minY - display.minY, f.width, f.height]
                let seen = f.intersection(display)
                if !seen.isNull { spot = CGPoint(x: seen.midX, y: seen.midY) }
            } else {
                out["gone"] = true
            }
        }
        if let spot {
            var hit: AXUIElement?
            pressed = nil
            if AXUIElementCopyElementAtPosition(element, Float(spot.x), Float(spot.y), &hit) == .success, let hit {
                let control = Self.control(around: hit)
                out["hit"] = Self.named(control)
                pressed = control
            }
            // The items of a closed menu still say where they were.
            if let target, AX.text(target, kAXRoleAttribute) == kAXMenuItemRole, hit.map({ AX.text($0, kAXRoleAttribute) }) != kAXMenuItemRole {
                out["gone"] = true
            }
        }
        // "OK" says nothing without the words of the dialog that it stands in.
        if let pressed, AX.text(pressed, kAXRoleAttribute) == kAXButtonRole, let dialog = Dialog(around: pressed) {
            out["dialog"] = dialog.text
            out["asks"] = dialog.asks
        }
        if site { out["site"] = Site.name(of: app, around: spot == nil ? focus : pressed) ?? "" }
        if let end { out["drop"] = Self.drop(end, from: spot == nil ? nil : pressed) }
        return out
    }

    /// The end of a drag, in the coordinates of events, and the app whose window is there.
    public struct End: Sendable { let at: CGPoint, app: pid_t? }

    @MainActor public func end(at point: CGPoint?) -> End? {
        point.map { CGPoint(x: $0.x + display.minX, y: $0.y + display.minY) }.map { End(at: $0, app: Own.app(at: $0)) }
    }

    /// What a drag is let go over, and whether it began there.
    private static func drop(_ end: End, from start: AXUIElement?) -> [String: Any] {
        // Nobody can tell whose window that is, so it counts as somebody else's.
        guard let pid = end.app else { return ["r": "", "s": "", "n": "", "app": "", "bundle": "unknown", "same": false] }
        var hit: AXUIElement?
        let there = AXUIElementCopyElementAtPosition(AX.app(pid), Float(end.at.x), Float(end.at.y), &hit) == .success ? hit.map(control(around:)) : nil
        let app = NSRunningApplication(processIdentifier: pid)
        let same = if let start, let there { CFEqual(start, there) } else { false }
        return (there.map(named) ?? ["r": "", "s": "", "n": ""]).merging(["app": app?.localizedName ?? "", "bundle": app?.bundleIdentifier ?? "", "same": same]) { $1 }
    }

    /// The last lines of a terminal, where a program may wait for an answer.
    private static func tail(of app: AXUIElement, _ bundle: String) -> String {
        guard ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"].contains(bundle),
              let focus = AX.element(app, kAXFocusedUIElementAttribute), AX.text(focus, kAXRoleAttribute) == kAXTextAreaRole else { return "" }
        let text = AX.text(focus, kAXValueAttribute).suffix(8000)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(80).joined(separator: "\n")
    }

    private static func named(_ element: AXUIElement) -> [String: Any] {
        let role = AX.text(element, kAXRoleAttribute), name = AX.name(element)
        return ["r": role, "s": Cover.sub(role, AX.text(element, kAXSubroleAttribute), name), "n": name]
    }

    /// The button around a label or a picture.
    private static func control(around element: AXUIElement) -> AXUIElement {
        let pressed = [kAXButtonRole, "AXLink", kAXMenuItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole,
                       kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
        var current = element
        for _ in 0..<4 {
            if pressed.contains(AX.text(current, kAXRoleAttribute)) { return current }
            guard let parent = AX.element(current, kAXParentAttribute) else { break }
            current = parent
        }
        return element
    }

    // MARK: Another display

    /// Takes a picture of the display with this number, counted from the left, and lists its windows.
    /// The list of controls stays the one of the front window. No fields mean that it is not there.
    public func peek(at number: Int, app: NSRunningApplication?, hide: [String], part: CGRect?) async -> Sight {
        let all = Self.displays()
        guard all.indices.contains(number - 1) else { return Sight(fields: [:]) }
        let screen = all[number - 1], frame = CGDisplayBounds(screen)
        // Password fields of all windows there are looked for, because none of them is in the list.
        guard let app, let shot = await photograph(screen, of: app, beside: nil, hide: hide, part: part.flatMap { Self.points($0, on: frame.size) }, listed: { [:] }) else { return Sight(fields: [:]) }
        var list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        if narrow { list.removeAll { $0[kCGWindowOwnerPID as String] as? pid_t != app.processIdentifier } }
        let windows = Self.windows(list, on: frame, hide: hide) { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
        return Sight(fields: ["display": number, "windows": windows], picture: shot.data)
    }

    /// All displays from left to right. Of two that show the same, only one counts.
    private static func displays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return inOrder(ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) })
    }

    /// How many displays there are, and which one this is. Nothing with only one.
    private static func place(of screen: CGDirectDisplayID) -> [String: Any] {
        let all = displays()
        guard all.count > 1, let place = all.firstIndex(of: screen) else { return [:] }
        return ["displays": all.count, "display": place + 1]
    }

    static func inOrder(_ all: [(id: CGDirectDisplayID, frame: CGRect)]) -> [CGDirectDisplayID] {
        all.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }.map(\.id)
    }

    /// From pixels of the whole picture of a display to its points. Nil means all of it.
    static func points(_ part: CGRect, on size: CGSize) -> CGRect? {
        let scale = max(max(size.width, size.height) / longest, 1)
        let real = CGRect(x: part.minX * scale, y: part.minY * scale, width: part.width * scale, height: part.height * scale)
            .intersection(CGRect(origin: .zero, size: size))
        return real.width > 8 && real.height > 8 ? real : nil
    }

    /// The windows whose middle is on this display, front to back, without Fastdive's own and those of private apps.
    static func windows(_ list: [[String: Any]], on frame: CGRect, hide: [String], bundle: (pid_t) -> String?) -> [[String: String]] {
        list.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let app = window[kCGWindowOwnerPID as String] as? pid_t, app != ProcessInfo.processInfo.processIdentifier,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let place = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  place.width > 60, place.height > 60, frame.contains(CGPoint(x: place.midX, y: place.midY)),
                  !hide.contains(bundle(app) ?? "") else { return nil }
            return ["app": window[kCGWindowOwnerName as String] as? String ?? "", "title": window[kCGWindowName as String] as? String ?? ""]
        }
    }

    // MARK: The picture

    /// The only way to a picture. Passwords are black in it. A field can move at any moment, so what
    /// counts is where it was before the picture, in the list, and after it. `listed` are the password
    /// fields that the list has found by the end, and `window` is the one that the list is about.
    private func photograph(_ screen: CGDirectDisplayID, of app: NSRunningApplication, beside window: AXUIElement?, hide: [String], part: CGRect?,
                            listed: () async -> Cover.Places) async -> (data: Data, width: Int)? {
        let bounds = CGDisplayBounds(screen), narrow = narrow
        async let beside = Cover.secrets(beside: window, of: app.processIdentifier, on: bounds, hide: hide, only: narrow)
        var before = Cover.places(lock.withLock { secrets })
        guard let first = await capture(screen, of: app, hide: hide, part: part, narrow: narrow) else { return nil }
        // Most pictures have no password in them, so they need not wait for the list.
        async let plain = Self.jpeg(first)
        let found = await listed().merging(await beside) { $0.union($1) }
        // Places in the list are always in pixels of the whole picture.
        let width = part == nil ? first.width : Int(bounds.width * min(Self.longest / max(bounds.width, bounds.height), 1))
        if found.isEmpty, before.isEmpty {
            lock.withLock { secrets = [] }
            return await plain.map { ($0, width) }
        }
        var image = first
        if !Set(found.keys).isSubset(of: before.keys) {
            // Nobody knows where a new one was before this picture, so it takes another.
            before.merge(Cover.places(found.keys)) { $0.union($1) }
            guard let again = await capture(screen, of: app, hide: hide, part: part, narrow: narrow) else { return nil }
            image = again
        }
        // One that is not in the list may have gone right after the picture, or be behind another app.
        let gone = before.filter { found[$0.key] == nil && Cover.isOnTop($0.key, $0.value) }
        let places = [found, before.filter { found[$0.key] != nil }, Cover.places(found.keys), gone].reduce(into: Cover.Places()) { $0.merge($1) { $0.union($1) } }
        lock.withLock { secrets = Set(found.keys) }
        let area = (part ?? CGRect(origin: .zero, size: bounds.size)).offsetBy(dx: bounds.minX, dy: bounds.minY)
        return Cover.paint(image, of: area, over: Array(places.values)).flatMap(Self.jpeg).map { ($0, width) }
    }

    private func capture(_ screen: CGDirectDisplayID, of app: NSRunningApplication, hide: [String], part: CGRect?, narrow: Bool) async -> CGImage? {
        let own = ProcessInfo.processInfo.processIdentifier, front = (pid: app.processIdentifier, name: app.localizedName ?? "")
        for again in [true, false] {
            guard Rights.eyes, let (content, known) = await shareable(), let display = content.displays.first(where: { $0.displayID == screen }) else { return nil }
            let filter: SCContentFilter
            if narrow {
                let shown = content.applications.filter { Cover.belongs($0.bundleIdentifier, $0.applicationName, $0.processID, to: front) }
                if shown.isEmpty {
                    forget()
                    continue
                }
                filter = SCContentFilter(display: display, including: shown, exceptingWindows: [])
            } else {
                let out = content.applications.filter { $0.processID == own || hide.contains($0.bundleIdentifier) || (Cover.popsUp($0.bundleIdentifier) && $0.processID != front.pid) }
                filter = SCContentFilter(display: display, excludingApplications: out, exceptingWindows: [])
            }
            let config = SCStreamConfiguration()
            // Always said, or a picture of one app alone starts at its window, and nothing is where the list says.
            config.sourceRect = part ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
            let size = config.sourceRect.size
            let room = Self.longest / max(size.width, size.height)
            let scale = min(room, part == nil ? 1 : CGFloat(filter.pointPixelScale))
            config.width = Int(size.width * scale)
            config.height = Int(size.height * scale)
            config.showsCursor = false
            config.colorSpaceName = CGColorSpace.sRGB
            config.backgroundColor = Cover.grey
            let image = await Self.within(3) { try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) }
            // An app that has its first window since then may be one that no picture shows.
            if image != nil, !again || Cover.Pane.apps.isSubset(of: known) { return image }
            forget()
        }
        return nil
    }

    /// The part of macOS that takes pictures sometimes never answers, and a request must not wait for that.
    static func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
        let (answers, to) = AsyncStream.makeStream(of: T?.self)
        let tasks = [Task { _ = to.yield(await work()) }, Task { try? await Task.sleep(for: .seconds(seconds)); to.yield(nil) }]
        defer { tasks.forEach { $0.cancel() } }
        for await answer in answers { return answer }
        return nil
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: Self.quality] as CFDictionary)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }

    /// The displays and apps that can be photographed. The list is slow to get, so it is kept
    /// for as long as no app starts or ends.
    private func shareable() async -> (SCShareableContent, Set<pid_t>)? {
        if let (known, at, apps) = lock.withLock({ content }), Date().timeIntervalSince(at) < 60 { return (known, apps) }
        let apps = Cover.Pane.apps
        guard let new = await Self.within(3, { try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }) else { return nil }
        let known = apps.union(new.applications.map(\.processID))
        lock.withLock { content = (new, Date(), known) }
        return (new, known)
    }

    /// Call when an app starts or ends, or a display changes.
    public func forget() { lock.withLock { content = nil } }

    private static func screen(under window: CGRect?) -> CGDirectDisplayID {
        let point = window.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGEvent(source: nil)?.location ?? .zero
        var id = CGMainDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }
}
