import AppKit
import Carbon.HIToolbox

/// Moves the pointer, presses keys and opens things. Every event carries a tag, so that
/// Fastdive can tell its own hand from the person's.
public final class Hands: @unchecked Sendable {
    public static let tag: Int64 = 0x4644_4956

    private let source = CGEventSource(stateID: .combinedSessionState)
    private let queue = DispatchQueue(label: "co.velofy.fastdive.hands", qos: .userInteractive)
    private let lock = NSLock()
    private var turn = 0
    private var haste = Pace.balanced
    /// How many keys and buttons are down.
    private var down = 0
    /// The turn of the step under way, the keys that it holds, and where it put the pointer last. Only the queue uses these.
    private var mine = 0
    private var held: [Modifier] = []
    private var last = CGPoint.zero
    public let apps = Apps()

    /// Whether a click at a place, or a key without one, would go to a window of Fastdive itself. Only the
    /// person sets something there. See `Own`.
    var isOwn: @MainActor (CGPoint?) -> Bool = { $0.map(Own.isHit) ?? Own.hasKeys }

    /// Where its events go. A test keeps them.
    var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    /// Where the pointer is. In a test it is where the last event went.
    var pointer: () -> CGPoint = { CGEvent(source: nil)?.location ?? .zero }

    /// It counts from the next glide on, so somebody can say "faster" while it works.
    public var pace: Pace {
        get { lock.withLock { haste } }
        set { lock.withLock { haste = newValue } }
    }

    public init() {
        source?.localEventsSuppressionInterval = 0
    }

    /// Ends the step under way, at once.
    public func halt() { lock.withLock { turn += 1 } }

    /// Ends it, and waits until no button and no key is down any more. One that is down when the app quits
    /// would stay down for the person.
    public func letGo() {
        halt()
        for _ in 0..<100 where lock.withLock({ down > 0 }) { usleep(5000) }
    }

    /// The rest after a step, for people who follow with their eyes. A stop ends it.
    public func rest(turn mine: Int) async {
        let start = CACurrentMediaTime()
        while now == mine, CACurrentMediaTime() - start < pace.rest { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private struct Stopped: Error {}
    private struct Failure: Error { let why: String }

    /// Every `halt` begins a new turn.
    public var now: Int { lock.withLock { turn } }

    /// Runs a step that was asked for in `turn`. The answer is nil when it worked, or the reason
    /// why not.
    public func run(_ step: Command, on display: CGRect, front: NSRunningApplication?, turn mine: Int) async -> String? {
        let check = { [self] in if now != mine { throw Stopped() } }
        guard now == mine else { return "it was stopped" }
        switch step.verb {
        case "open_app": return await apps.open(step.text ?? "")
        case "open_url": return await apps.open(url: step.text ?? "", front: front)
        default: break
        }
        return await withCheckedContinuation { done in
            queue.async { [self] in
                do {
                    try check()
                    self.mine = mine
                    try perform(step, display, front, check)
                    done.resume(returning: nil)
                } catch let failure as Failure {
                    done.resume(returning: failure.why)
                } catch {
                    done.resume(returning: "it was stopped")
                }
            }
        }
    }

    /// Stops before it does something in a window of Fastdive itself.
    private func leaveOwn(_ place: CGPoint?, _ check: () throws -> Void) throws {
        let isOwn = isOwn
        // The app that the person works in may be on its way to the front.
        for _ in 0..<20 {
            if !DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { isOwn(place) } }) { return }
            try check()
            pause(0.025)
        }
        throw Failure(why: "a window of Fastdive itself is there, and only the person can use that. Ask them to close or move it")
    }

    private func perform(_ step: Command, _ display: CGRect, _ front: NSRunningApplication?, _ check: () throws -> Void) throws {
        let shift = { (p: CGPoint) in CGPoint(x: p.x + display.minX, y: p.y + display.minY) }
        let point = step.point.map(shift)
        switch step.verb {
        case "click", "double_click", "triple_click", "right_click", "choose": if let point { try leaveOwn(point, check) }
        // What it lets go there would land in a field.
        case "drag": for place in [point, step.end.map(shift)] { if let place { try leaveOwn(place, check) } }
        // The click before it brings the keys to where they belong.
        case "type": try leaveOwn(point, check)
        case "key": if step.key.flatMap(Sound.init) == nil { try leaveOwn(nil, check) }
        default: break
        }
        switch step.verb {
        case "click", "double_click", "triple_click", "right_click":
            guard let point else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            let app = front.map { AX.app($0.processIdentifier) }
            let item = app.flatMap { menuItem(at: point, in: $0) }
            try holding(step, check) { try click(point, right: step.verb == "right_click", times: ["double_click": 2, "triple_click": 3][step.verb ?? ""] ?? 1) }
            if let app, item != nil { try waitForMenu(at: point, in: app, check) }
        case "hover":
            if let point { try move(to: point, check) }
        case "choose":
            guard let point, let front else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            try click(point)
            try choose(step.text ?? "", at: point, in: front, check)
        case "drag":
            guard let point, let end = step.end.map(shift) else { throw Failure(why: "it has no place") }
            try move(to: point, check)
            let way = stride(from: 1, to: step.way?.count ?? 0, by: 2).map { shift(CGPoint(x: step.way![$0 - 1], y: step.way![$0])) }
            try holding(step, check) { try drag(from: point, to: end, along: way, check) }
        case "type":
            if let point {
                try move(to: point, check)
                try click(point)
                pause(max(0.05 * pace.part, 0.035))
            }
            if step.replace == true { press(CGKeyCode(kVK_ANSI_A), .maskCommand, character: "a") }
            let text = step.text ?? ""
            if text.isEmpty { press(CGKeyCode(kVK_Delete), []) } else { try write(text, check) }
        case "key":
            if let sound = Sound(rawValue: step.key ?? "") {
                for _ in 0..<min(max(Int(step.amount ?? 1), 1), 10) {
                    try check()
                    if let why = sound.press({ send($0, $0.flags) }) { throw Failure(why: why) }
                    pause(0.02)
                }
            } else {
                try key(step.key ?? "", Modifier.of(step).reduce(into: []) { $0.insert($1.flag) })
            }
        case "scroll":
            // Scrolling goes to what is under the pointer, so that has to be the front window.
            let window = front.flatMap { AX.window(of: AX.app($0.processIdentifier)) }.flatMap(AX.frame)
            if let point {
                try move(to: point, check)
            } else if let window, !window.contains(pointer()) {
                try move(to: CGPoint(x: window.midX, y: window.midY), check)
            }
            try holding(step, check) { try scroll(step.amount ?? 0, across: step.across ?? 0, check) }
        case "menu":
            guard let front else { throw Failure(why: "no app is in front") }
            try menu(step.text ?? "", of: front)
        case "wait":
            for _ in 0..<Int(min(max(step.amount ?? 1, 0.1), 5) * 20) {
                try check()
                pause(0.05)
            }
        default:
            throw Failure(why: "Fastdive cannot do this")
        }
        try check()
    }

    // MARK: Pointer

    private func move(to end: CGPoint, dragging: Bool = false, _ check: () throws -> Void) throws {
        let glide = Glide(from: dragging ? last : pointer(), to: end), seconds = glide.seconds * pace.part
        last = glide.from
        let start = CACurrentMediaTime()
        var time = 0.0
        repeat {
            try check()
            time = CACurrentMediaTime() - start
            // An app may draw what the drag does, so that goes straight.
            let part = seconds > 0 ? time / seconds : 1
            post(dragging ? .leftMouseDragged : .mouseMoved, dragging ? glide.line(at: part) : glide.place(at: part * glide.seconds))
            if time < seconds { pause(1 / 120) }
        } while time < seconds
        // A click that comes with the pointer still on its way can miss what lights up under it.
        pause(0.012)
    }

    /// Goes through all these places, one at each tick of the engine. They come as slowly at every pace,
    /// because the form of a stroke would suffer.
    private func follow(_ way: [CGPoint], _ check: () throws -> Void) throws {
        let start = CACurrentMediaTime()
        for (i, place) in way.enumerated() {
            try check()
            post(.leftMouseDragged, place)
            // Events that come at once are one to many apps, and the corner between them is lost.
            pause(max(start + Double(i + 1) * 0.008 - CACurrentMediaTime(), 0.002))
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint, along way: [CGPoint], _ check: () throws -> Void) throws {
        try take()
        defer { give() }
        post(.leftMouseDown, start)
        do {
            // Lists and canvases pick a thing up only when the button has been down for some frames.
            try linger(0.06, least: 0.035, check)
            if way.isEmpty { try move(to: end, dragging: true, check) } else { try follow(way, check) }
            // Without a rest it is a flick, and what takes the drop has not seen it yet. It looks for that when the pointer moves.
            try linger(0.03, least: 0.018, check)
            post(.leftMouseDragged, end)
            try linger(0.03, least: 0.018, check)
        } catch {
            // Nobody has weighed the place where it was stopped, so nothing is let go there. It goes back to
            // where it began, without the keys, or a copy would stay there.
            release()
            post(.leftMouseDragged, start)
            pause(0.02)
            post(.leftMouseUp, start)
            throw error
        }
        post(.leftMouseUp, end)
    }

    private func click(_ point: CGPoint, right: Bool = false, times: Int = 1) throws {
        for n in 1...times {
            try take()
            post(right ? .rightMouseDown : .leftMouseDown, point, clicks: n)
            pause(0.014)
            post(right ? .rightMouseUp : .leftMouseUp, point, clicks: n)
            give()
            if n < times { pause(0.04 * pace.part) }
        }
    }

    private func post(_ type: CGEventType, _ point: CGPoint, clicks: Int = 1) {
        let button: CGMouseButton = type == .rightMouseDown || type == .rightMouseUp ? .right : .left
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
        // Views that turn or pan look only at how far it went, and that is not in an event by itself.
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(point.x.rounded() - last.x.rounded()))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(point.y.rounded() - last.y.rounded()))
        last = point
        send(e, flags)
    }

    /// Down and to the right are positive.
    private func scroll(_ lines: Double, across: Double, _ check: () throws -> Void) throws {
        let (down, right) = (-min(max(lines, -400), 400) * 18, -min(max(across, -400), 400) * 18)
        let count = min(max(Int(max(abs(down), abs(right)) / 60), 4), 24)
        var sent = (down: 0, right: 0)
        for i in 1...count {
            try check()
            let part = Double(i) / Double(count), upTo = (down: Int(down * part), right: Int(right * part))
            if let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(upTo.down - sent.down), wheel2: Int32(upTo.right - sent.right), wheel3: 0) { send(e, flags) }
            sent = upTo
            pause(0.007)
        }
    }

    // MARK: Held keys

    /// A key that changes what the mouse does.
    private struct Modifier {
        let flag: CGEventFlags, code: Int

        static func of(_ step: Command) -> [Modifier] {
            [(step.ctrl, Modifier(flag: .maskControl, code: kVK_Control)), (step.opt, Modifier(flag: .maskAlternate, code: kVK_Option)),
             (step.shift, Modifier(flag: .maskShift, code: kVK_Shift)), (step.cmd, Modifier(flag: .maskCommand, code: kVK_Command))].filter { $0.0 == true }.map(\.1)
        }
    }

    private var flags: CGEventFlags { held.reduce(into: []) { $0.insert($1.flag) } }

    /// Does this with the keys of the step down. Most apps read them from the event of the mouse, and some
    /// only keep track of the keys, so it tells both. Whatever ends the work, the keys come up.
    private func holding(_ step: Command, _ check: () throws -> Void, _ work: () throws -> Void) throws {
        let keys = Modifier.of(step)
        guard !keys.isEmpty else { return try work() }
        defer { release() }
        for key in keys {
            try take()
            held.append(key)
            strike(key, down: true)
        }
        // The tool or the pointer of an app changes with the key, and that takes a frame or two.
        try linger(0.035, least: 0.035, check)
        try work()
        pause(0.012)
    }

    /// The last key comes up first.
    private func release() {
        while let key = held.popLast() {
            strike(key, down: false)
            give()
        }
    }

    private func strike(_ key: Modifier, down: Bool) {
        if let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: down) { send(e, flags) }
    }

    /// A key or a button goes down, if the step may still run. Each one needs a `give` when it is up.
    private func take() throws {
        try lock.withLock {
            guard turn == mine else { throw Stopped() }
            down += 1
        }
    }

    private func give() { lock.withLock { down -= 1 } }

    /// A pause while something is down, so a stop has to end it. At a quicker pace it is shorter, but never
    /// than apps need.
    private func linger(_ seconds: Double, least: Double, _ check: () throws -> Void) throws {
        let end = CACurrentMediaTime() + max(seconds * pace.part, least)
        while case let left = end - CACurrentMediaTime(), left > 0 {
            try check()
            pause(min(left, 0.01))
        }
        try check()
    }

    // MARK: Keys

    /// Types without the clipboard, so what the person copied stays there.
    private func write(_ text: String, _ check: () throws -> Void) throws {
        var chunk: [UniChar] = []
        func flush() throws {
            guard !chunk.isEmpty else { return }
            try check()
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                send(e, [])
            }
            chunk.removeAll(keepingCapacity: true)
            pause(0.004)
        }
        for c in text {
            if c == "\n" || c == "\r\n" || c == "\t" {
                try flush()
                press(CGKeyCode(c == "\t" ? kVK_Tab : kVK_Return), [])
                pause(0.01)
                continue
            }
            let units = Array(String(c).utf16)
            if chunk.count + units.count > 18 { try flush() }
            chunk += units
        }
        try flush()
    }

    /// Writes letters for as long as `fine` says so, for dictation. A new line is not for the keys to
    /// make, because Return sends what stands in a chat. Whether all of it was written.
    func write(_ text: String, while fine: @escaping () -> Bool, newLine: @escaping () -> Void) async -> Bool {
        await whole(fine) { [self] check in
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 {
                    try check()
                    newLine()
                    pause(0.01)
                }
                try write(line.replacingOccurrences(of: "\t", with: " "), check)
            }
            return true
        }
    }

    /// Takes letters back in the way that `how` knows, for as long as `fine` says so.
    func erase(while fine: @escaping () -> Bool, _ how: @escaping () -> Bool) async -> Bool {
        await whole(fine) { check in
            try check()
            return how()
        }
    }

    private func whole(_ fine: @escaping () -> Bool, _ work: @escaping (() throws -> Void) throws -> Bool) async -> Bool {
        let mine = now
        return await withCheckedContinuation { done in
            queue.async { [self] in
                done.resume(returning: (try? work { if now != mine || !fine() { throw Stopped() } }) ?? false)
            }
        }
    }

    func press(_ name: String, _ held: CGEventFlags) { try? key(name, held) }

    private func key(_ name: String, _ held: CGEventFlags) throws {
        if let code = Self.named[name] { return press(CGKeyCode(code), held) }
        guard let code = Layout.code(for: name) else { throw Failure(why: "this keyboard has no \(name) key") }
        press(code.key, code.shift ? held.union(.maskShift) : held)
    }

    private func press(_ code: CGKeyCode, _ held: CGEventFlags, character: String? = nil) {
        let code = character.flatMap { Layout.code(for: $0)?.key } ?? code
        lock.withLock { down += 1 }
        defer { give() }
        for down in [true, false] {
            if let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) { send(e, held) }
            pause(0.006)
        }
    }

    /// The flags are always set, so that a key which the person still holds does not count.
    private func send(_ e: CGEvent, _ flags: CGEventFlags) {
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        post(e)
    }

    private func pause(_ seconds: Double) { usleep(UInt32(seconds * 1_000_000)) }

    private static let named: [String: Int] = {
        var all = ["return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "forward_delete": kVK_ForwardDelete,
                   "escape": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
                   "home": kVK_Home, "end": kVK_End, "page_up": kVK_PageUp, "page_down": kVK_PageDown]
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13,
                         kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19]
        for (i, code) in functions.enumerated() { all["f\(i + 1)"] = code }
        return all
    }()

    // MARK: Menus

    private func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces)
    }

    private func menuItem(at point: CGPoint, in app: AXUIElement) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let hit,
              AX.text(hit, kAXRoleAttribute) == kAXMenuItemRole else { return nil }
        return hit
    }

    /// A menu blinks and fades after a choice, and swallows every click until it is gone.
    private func waitForMenu(at point: CGPoint, in app: AXUIElement, _ check: () throws -> Void) throws {
        for _ in 0..<40 where menuItem(at: point, in: app) != nil {
            try check()
            pause(0.015)
        }
        pause(0.12)
    }

    /// Picks an item of the pop-up that was just clicked, as soon as its menu is there.
    private func choose(_ name: String, at point: CGPoint, in app: NSRunningApplication, _ check: () throws -> Void) throws {
        let element = AX.app(app.processIdentifier)
        for _ in 0..<40 {
            try check()
            pause(0.015)
            guard let item = menuItem(at: point, in: element), let menu = AX.element(item, kAXParentAttribute) else { continue }
            let items = AX.elements(menu, kAXChildrenAttribute)
            if let choice = items.first(where: { plain(AX.name($0)) == plain(name) }) {
                AXUIElementPerformAction(choice, kAXPressAction as CFString)
                return try waitForMenu(at: point, in: element, check)
            }
            press(CGKeyCode(kVK_Escape), [])
            let known = items.map(AX.name).filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
            throw Failure(why: "there is no \(name) here, only: \(known)")
        }
        throw Failure(why: "no menu opened there. Look at the new screen")
    }

    /// Presses a menu item by its path, without opening the menu.
    private func menu(_ path: String, of app: NSRunningApplication) throws {
        let names = path.split(separator: ">").map { plain(String($0)) }.filter { !$0.isEmpty }
        guard names.count > 1, let bar = AX.element(AX.app(app.processIdentifier), kAXMenuBarAttribute) else {
            throw Failure(why: "a menu path looks like File > Save")
        }
        var items = AX.elements(bar, kAXChildrenAttribute)
        for (i, name) in names.enumerated() {
            guard let item = items.first(where: { plain(AX.text($0, kAXTitleAttribute)) == name }) else {
                let known = items.map { AX.text($0, kAXTitleAttribute) }.filter { !$0.isEmpty }.prefix(40).joined(separator: ", ")
                throw Failure(why: "there is no \(name) here, only: \(known)")
            }
            if i == names.count - 1 {
                guard AX.get(item, kAXEnabledAttribute) as? Bool != false else { throw Failure(why: "\(name) is greyed out") }
                // Some apps answer only after the window that the item opens has closed.
                let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
                guard result == .success || result == .cannotComplete else { throw Failure(why: "the menu did not answer") }
            } else {
                items = AX.elements(item, kAXChildrenAttribute).first.map { AX.elements($0, kAXChildrenAttribute) } ?? []
            }
        }
    }
}

/// Which key makes a character on the person's own keyboard.
enum Layout {
    /// The keyboard in use. macOS tells it on the main thread, and now and then stops an app that asks
    /// on another one. So nothing else may call this.
    @MainActor static func read() -> Data? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
    }

    /// The hands ask from their own queue. The main thread never waits for them, so they can wait for it.
    static func code(for name: String) -> (key: CGKeyCode, shift: Bool)? {
        let ask: @Sendable () -> Data? = { MainActor.assumeIsolated { read() } }
        guard let data = Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask) else { return nil }
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for shift in [false, true] {
                for code in 0..<UInt16(128) {
                    var dead: UInt32 = 0
                    var length = 0
                    var out = [UniChar](repeating: 0, count: 4)
                    let held = shift ? UInt32(shiftKey >> 8) : 0
                    UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), held, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                   &dead, 4, &length, &out)
                    if length > 0, String(utf16CodeUnits: out, count: length).lowercased() == name { return (CGKeyCode(code), shift) }
                }
            }
            return nil
        }
    }
}

/// The apps on this Mac, by name.
public final class Apps: @unchecked Sendable {
    private let lock = NSLock()
    private var places: [String: URL] = [:]

    public var names: [String] { lock.withLock { Array(places.keys) } }

    public func scan() {
        let folders = ["/System/Applications", "/System/Applications/Utilities", "/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var found = ["Finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for folder in folders {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                found[String(item.dropLast(4))] = URL(fileURLWithPath: "\(folder)/\(item)")
            }
        }
        lock.withLock { places = found }
    }

    private func place(_ name: String) -> URL? {
        let wanted = name.lowercased().replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespaces)
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.localizedName?.lowercased() == wanted }) {
            return running.bundleURL
        }
        let all = lock.withLock { places }
        let exact = all.first { $0.key.lowercased() == wanted }
        // "Chrome" is Google Chrome, and "Photoshop" is Adobe Photoshop 2027.
        return (exact ?? all.filter { " \($0.key.lowercased()) ".contains(" \(wanted) ") }.min { $0.key.count < $1.key.count })?.value
    }

    func open(_ name: String) async -> String? {
        if place(name) == nil { scan() }
        guard let url = place(name) else { return "there is no app called \(name) on this Mac" }
        return await start { try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
    }

    /// Opens an address in the browser that is in front, or else in the person's own.
    func open(url text: String, front: NSRunningApplication?) async -> String? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) else { return "this is not a web address" }
        let browsers = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://velofy.co")!)
        return await start {
            if let app = front?.bundleURL, browsers.contains(app) {
                return try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
            }
            return try await NSWorkspace.shared.open(url, configuration: .init())
        }
    }

    /// Waits until the app is in front with a window, for three seconds at most.
    private func start(_ launch: () async throws -> NSRunningApplication) async -> String? {
        do {
            let pid = try await launch().processIdentifier
            for _ in 0..<120 {
                let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
                if front == pid, AX.window(of: AX.app(pid)) != nil { return nil }
                try await Task.sleep(for: .milliseconds(25))
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
