import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// The place where the person's text cursor is.
public struct Spot: @unchecked Sendable {
    public var app = "", bundle = ""
    public var role = "", sub = "", name = ""
    /// macOS has locked the keyboard for a password.
    public var locked = false
    /// It takes text, and more than one line of it.
    public var writable = false, lines = false
    /// The last letters before the cursor, or nil when the app does not tell.
    public var before: String?
    /// The cursor itself, in the coordinates of events.
    public var caret: CGRect?
    /// The field. It is equal to itself each time.
    public var field: AnyHashable?

    public init() {}
}

/// Where dictation writes: the Mac, or what stands in for it in a test.
public protocol Desk: Sendable {
    func look() async -> Spot
    /// Writes at the cursor, for as long as that is in the same field. Whether all of it was written.
    func write(_ text: String, in spot: Spot) async -> Bool
    /// Takes `text` back, which stands right before the cursor. If the app does not tell what stands
    /// there, only somebody who is `sure` of it can.
    func erase(_ text: String, in spot: Spot, sure: Bool) async -> Bool
    /// Names and other rare words in the front window, for the recognizer.
    func names() async -> [String]
    func halt()
}

/// The Mac's own cursor. It never presses Return, so nothing is ever sent or run by it.
public final class Pen: Desk, @unchecked Sendable {
    private let hands = Hands()
    /// Reading an app can take a moment, so it has a thread of its own.
    private let queue = DispatchQueue(label: "co.velofy.fastdive.pen", qos: .userInteractive)

    public init() {}

    public func halt() { hands.halt() }

    public func look() async -> Spot {
        let front = await MainActor.run { Eyes.front }
        return await withCheckedContinuation { done in queue.async { done.resume(returning: Self.look(front)) } }
    }

    /// The control that gets the keys. It can belong to a panel, such as Spotlight, whose app is not in front.
    private static func focus(_ front: pid_t?) -> AXUIElement? {
        let all = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(all, 0.3)
        return AX.element(all, kAXFocusedUIElementAttribute) ?? front.flatMap { AX.element(AX.app($0), kAXFocusedUIElementAttribute) }
    }

    private static func look(_ front: NSRunningApplication?) -> Spot {
        var spot = Spot()
        spot.locked = IsSecureEventInputEnabled()
        let focus = focus(front?.processIdentifier)
        var pid = front?.processIdentifier ?? 0
        if let focus { AXUIElementGetPid(focus, &pid) }
        let app = pid == front?.processIdentifier ? front : NSRunningApplication(processIdentifier: pid)
        (spot.app, spot.bundle) = (app?.localizedName ?? "", app?.bundleIdentifier ?? "")
        // Its own windows are not a place to write in.
        guard let focus, pid != getpid() else { return spot }
        AXUIElementSetMessagingTimeout(focus, 0.3)
        (spot.role, spot.sub, spot.name) = (AX.text(focus, kAXRoleAttribute), AX.text(focus, kAXSubroleAttribute), AX.name(focus))
        spot.field = Field(element: focus)
        // Not a letter is read where nothing may be written.
        guard Dictate.shut(spot) == nil else { return spot }
        let range = range(of: focus)
        let line = [kAXTextFieldRole, kAXComboBoxRole].contains(spot.role) || spot.sub == "AXSearchField"
        // Letters that go to a page or a list are shortcuts there, and those can delete things.
        spot.writable = line || spot.role == kAXTextAreaRole || (range != nil || spot.role == "AXWebArea") && AX.settable(focus, kAXValueAttribute)
        spot.lines = spot.writable && !line
        guard spot.writable else { return spot }
        if let range {
            let from = max(range.location - 60, 0)
            spot.before = range.location == 0 ? "" : text(of: focus, CFRange(location: from, length: range.location - from))
        }
        spot.caret = caret(in: focus, range, small: line)
        return spot
    }

    private struct Field: Hashable {
        let element: AXUIElement
        static func == (a: Field, b: Field) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private static func range(of field: AXUIElement) -> CFRange? {
        guard let value = AX.get(field, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) && range.location >= 0 ? range : nil
    }

    private static func text(of field: AXUIElement, _ range: CFRange) -> String? {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else { return nil }
        if let text = AX.ask(field, kAXStringForRangeParameterizedAttribute, value) as? String { return text }
        let all = AX.text(field, kAXValueAttribute) as NSString
        guard all.length < 100_000, range.location + range.length <= all.length, range.length > 0 else { return nil }
        return all.substring(with: NSRange(location: range.location, length: range.length))
    }

    /// Where the cursor blinks. Pages say it in another way than the Mac's own fields.
    private static func caret(in field: AXUIElement, _ range: CFRange?, small: Bool) -> CGRect? {
        func box(_ value: CFTypeRef?) -> CGRect? {
            guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
            var box = CGRect.zero
            guard AXValueGetValue(value as! AXValue, .cgRect, &box), box.height > 4, box.height < 200, box.minX.isFinite, box.minY.isFinite else { return nil }
            return CGRect(x: box.maxX, y: box.minY, width: 1, height: box.height)
        }
        let frame = AX.frame(field)
        let fits = { (r: CGRect) in frame?.insetBy(dx: -20, dy: -20).intersects(r) ?? true }
        if let range {
            for part in [CFRange(location: range.location, length: 0), CFRange(location: max(range.location - 1, 0), length: 1)] {
                var part = part
                if let value = AXValueCreate(.cfRange, &part), let found = box(AX.ask(field, kAXBoundsForRangeParameterizedAttribute, value)), fits(found) { return found }
            }
        }
        if let mark = AX.get(field, "AXSelectedTextMarkerRange"), let found = box(AX.ask(field, "AXBoundsForTextMarkerRange", mark)), fits(found) { return found }
        return small ? frame.map { CGRect(x: $0.minX + 8, y: $0.minY, width: 1, height: $0.height) } : nil
    }

    // MARK: Writing

    /// Whether the keys still go to this field, and no password is asked for.
    private static func stays(_ spot: Spot) -> Bool {
        guard !IsSecureEventInputEnabled(), let field = spot.field?.base as? Field else { return false }
        var pid = pid_t(0)
        AXUIElementGetPid(field.element, &pid)
        return focus(pid).map { CFEqual($0, field.element) } ?? false
    }

    public func write(_ text: String, in spot: Spot) async -> Bool {
        guard let field = spot.field?.base as? Field else { return false }
        return await hands.write(text, while: { Self.stays(spot) }, newLine: { [hands] in
            // An app that takes the line itself sees no key, so it cannot send anything.
            if AX.settable(field.element, kAXSelectedTextAttribute),
               AXUIElementSetAttributeValue(field.element, kAXSelectedTextAttribute as CFString, "\n" as CFString) == .success,
               let at = Self.range(of: field.element), at.location > 0, Self.text(of: field.element, CFRange(location: at.location - 1, length: 1))?.first?.isNewline == true { return }
            // Chats send with Return, and begin a new line with this.
            hands.press("return", .maskShift)
        })
    }

    public func erase(_ text: String, in spot: Spot, sure: Bool) async -> Bool {
        guard let field = (spot.field?.base as? Field)?.element else { return false }
        let count = text.utf16.count
        let plain = { (s: String) in String(s.map { $0.isNewline ? "\n" : $0 }) }
        return await hands.erase(while: { Self.stays(spot) }) { [hands] in
            if let at = Self.range(of: field), at.length == 0, at.location >= count, var part = Optional(CFRange(location: at.location - count, length: count)), let there = Self.text(of: field, part) {
                // Somebody wrote or corrected something there.
                guard plain(there) == plain(text) else { return false }
                if let value = AXValueCreate(.cfRange, &part), AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success,
                   let now = Self.range(of: field), now.location == part.location, now.length == part.length {
                    hands.press("delete", [])
                    return true
                }
            }
            // One key takes back one letter, but not in every script.
            guard sure, text.count < 500, text.allSatisfy({ $0.unicodeScalars.count == 1 && $0.unicodeScalars.first!.value < 0x530 || $0.isPunctuation }) else { return false }
            for _ in text { hands.press("delete", []) }
            return true
        }
    }

    // MARK: Names

    public func names() async -> [String] {
        let front = await MainActor.run { Eyes.front }
        guard let front, front != .current else { return [] }
        return await withCheckedContinuation { done in
            queue.async {
                var texts: [String] = [], visits = 0
                let deadline = Date() + 0.15
                func walk(_ element: AXUIElement, _ depth: Int) {
                    guard visits < 400, depth < 40, Date() < deadline else { return }
                    visits += 1
                    let v = AX.many(element, [kAXSubroleAttribute, kAXTitleAttribute, kAXValueAttribute, kAXVisibleChildrenAttribute, kAXChildrenAttribute] as CFArray)
                    guard v.count == 5, v[0] as? String != "AXSecureTextField" else { return }
                    texts += [v[1], v[2]].compactMap { ($0 as? String).map { String($0.suffix(2000)) } }
                    (v[3] as? [AXUIElement] ?? v[4] as? [AXUIElement] ?? []).forEach { walk($0, depth + 1) }
                }
                if let window = AX.window(of: AX.app(front.processIdentifier)) { walk(window, 0) }
                done.resume(returning: Self.names(in: texts))
            }
        }
    }

    /// The words that look like names: Anish, SignedBooks, macOS, B2B.
    static func names(in texts: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for text in texts {
            for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }) where word.count > 2 && word.count < 30 {
                guard word.contains(where: \.isUppercase), word.contains(where: \.isLetter), seen.insert(String(word)).inserted else { continue }
                out.append(String(word))
                if out.count == 80 { return out }
            }
        }
        return out
    }
}
