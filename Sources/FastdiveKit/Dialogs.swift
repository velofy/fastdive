import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CFastdive

/// A sheet, an alert, or a dialog on a web page, with what it says.
public struct Dialog: @unchecked Sendable {
    let element: AXUIElement
    /// Its title and its words. It is empty when they could not all be read.
    public let text: String
    /// Its buttons that can be pressed.
    public let names: [String]
    let buttons: [AXUIElement]
    /// It has nothing but words and buttons, so it is a question. A form or a file picker is not.
    public let asks: Bool

    private static let mostNodes = 300
    private static let mostSeconds = 0.15

    init(element: AXUIElement, text: String, names: [String], buttons: [AXUIElement] = [], asks: Bool = true) {
        (self.element, self.text, self.names, self.buttons, self.asks) = (element, text, names, buttons, asks)
    }

    // MARK: Finding it

    static func isBox(_ role: String, _ sub: String, modal: Bool) -> Bool {
        role == kAXSheetRole || ["AXApplicationDialog", "AXApplicationAlertDialog"].contains(sub)
            || role == kAXWindowRole && (modal || [kAXDialogSubrole, kAXSystemDialogSubrole].contains(sub))
    }

    static func isBox(_ element: AXUIElement) -> Bool {
        isBox(AX.text(element, kAXRoleAttribute), AX.text(element, kAXSubroleAttribute), modal: AX.get(element, kAXModalAttribute) as? Bool ?? false)
    }

    /// The dialog that `control` stands in.
    init?(around control: AXUIElement) {
        guard let box = Self.box(around: control) else { return nil }
        self.init(box)
    }

    private static func box(around control: AXUIElement) -> AXUIElement? {
        let wanted = [kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, kAXParentAttribute] as CFArray
        var current = control
        // Pages are nested deep.
        for _ in 0..<60 {
            let v = AX.many(current, wanted)
            guard v.count == 4, let role = v[0] as? String else { return nil }
            if isBox(role, v[1] as? String ?? "", modal: v[2] as? Bool ?? false) { return current }
            guard role != kAXWindowRole, let parent = v[3], CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            current = parent as! AXUIElement
        }
        return nil
    }

    /// The dialog that waits in front in an app, if there is one. It takes a few milliseconds.
    public init?(front pid: pid_t) {
        guard !IsSecureEventInputEnabled() else { return nil }
        let app = AX.app(pid)
        guard var box = AX.window(of: app) else { return nil }
        var found = Self.isBox(box)
        // A sheet can have a sheet of its own.
        for _ in 0..<4 {
            guard let sheet = AX.elements(box, kAXChildrenAttribute).last(where: { AX.text($0, kAXRoleAttribute) == kAXSheetRole }) else { break }
            (box, found) = (sheet, true)
        }
        if found {
            self.init(box)
        } else if let focus = AX.element(app, kAXFocusedUIElementAttribute) {
            // A page puts the focus into its dialog.
            self.init(around: focus)
        } else {
            return nil
        }
    }

    // MARK: Reading it

    private static let wanted = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXIdentifierAttribute,
    ] as CFArray
    /// Parts that a question may have beside its words and buttons.
    private static let quiet: Set = [
        kAXWindowRole, kAXSheetRole, kAXGroupRole, kAXImageRole, kAXScrollAreaRole, kAXScrollBarRole, kAXSplitGroupRole, kAXCheckBoxRole, kAXDisclosureTriangleRole, kAXProgressIndicatorRole, kAXBusyIndicatorRole,
        kAXLayoutAreaRole, kAXLayoutItemRole, kAXUnknownRole, kAXValueIndicatorRole, kAXSplitterRole, "AXWebArea", "AXLink", "AXListMarker",
    ]
    private static let ofWindow: Set = [kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, "AXFullScreenButton"]

    private init(_ box: AXUIElement) {
        var words: [String] = [], found: [(name: String, element: AXUIElement)] = []
        var visits = 0, whole = true, asks = true
        let deadline = Date().addingTimeInterval(Self.mostSeconds)

        func add(_ text: String) {
            let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty, words.last != text { words.append(text) }
        }
        func inside(_ element: AXUIElement, _ depth: Int) -> String {
            guard depth < 6 else { return "" }
            return AX.elements(element, kAXChildrenAttribute).map { AX.text($0, kAXRoleAttribute) == kAXStaticTextRole ? AX.name($0) : inside($0, depth + 1) }.filter { !$0.isEmpty }.joined(separator: " ")
        }
        func walk(_ element: AXUIElement, _ depth: Int) {
            visits += 1
            guard visits < Self.mostNodes, depth < 40, Date() < deadline else { return whole = false }
            let v = AX.many(element, Self.wanted)
            guard v.count == 8, let role = v[0] as? String else { return whole = false }
            let sub = v[1] as? String ?? "", title = v[2] as? String ?? "", about = v[3] as? String ?? "", value = v[4] as? String ?? ""
            if ["open-panel", "save-panel"].contains(v[7] as? String) { asks = false }
            switch role {
            case kAXStaticTextRole, "AXHeading":
                let own = [value, title, about].first { !$0.isEmpty }
                return add(own ?? inside(element, 0))
            case kAXButtonRole:
                if Self.ofWindow.contains(sub) { return }
                let name = title.isEmpty ? about : title
                if v[5] as? Bool ?? true { found.append(((name.isEmpty ? inside(element, 0) : name).split(whereSeparator: \.isWhitespace).joined(separator: " "), element)) }
                return
            case kAXTextAreaRole, kAXTextFieldRole:
                // Some alerts show their words in a field that nobody can write in.
                var writes = DarwinBoolean(false)
                if sub == kAXSecureTextFieldSubrole || AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writes) != .success || writes.boolValue { return asks = false }
                return add(value)
            case kAXListRole where sub.hasSuffix("ContentList") || sub.hasSuffix("DescriptionList"): break
            default: if !Self.quiet.contains(role) { asks = false }
            }
            if depth == 0 { add(title.isEmpty && role == kAXGroupRole ? about : title) }
            if role == kAXCheckBoxRole { return }
            (v[6] as? [AXUIElement] ?? []).forEach { walk($0, depth + 1) }
        }
        walk(box, 0)
        // Each part ends like a sentence, for the ear.
        let text = words.map { ".!?…:;,。？！।".contains($0.last!) ? $0 : $0 + "." }.joined(separator: " ")
        self.init(element: box, text: whole ? text : "", names: found.map(\.name), buttons: found.map(\.element), asks: asks && whole)
    }

    // MARK: Answering it

    /// Whether this is still the dialog that `other` was, with the same words.
    public func isSame(_ other: Dialog) -> Bool {
        var (a, b) = (text, other.text)
        return CFEqual(element, other.element) && names == other.names && a.withUTF8 { a in b.withUTF8 { b in fd_alike(a.baseAddress, a.count, b.baseAddress, b.count) } }
    }

    /// Presses one of its buttons, without the pointer.
    public func press(_ button: Int) -> Bool {
        guard buttons.indices.contains(button) else { return false }
        // Some apps answer only after what the button does is over.
        return [.success, .cannotComplete].contains(AXUIElementPerformAction(buttons[button], kAXPressAction as CFString))
    }
}

/// The buttons of a dialog that a yes and a no press. See `core/src/guard.rt`.
public struct Choice: Equatable, Sendable {
    public let yes: Int, no: Int?
    /// The yes is hard to undo.
    public let grave: Bool

    /// Nil when a yes cannot answer it, or when only the person may.
    public init?(app bundle: String, text: String, names: [String]) {
        var (bundle, text, names) = (bundle, text, names.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n"))
        let c = bundle.withUTF8 { b in text.withUTF8 { t in names.withUTF8 { n in fd_choice(b.baseAddress, b.count, t.baseAddress, t.count, n.baseAddress, n.count) } } }
        guard c.yes >= 0 else { return nil }
        (yes, no, grave) = (Int(c.yes), c.no < 0 ? nil : Int(c.no), c.grave)
    }

    /// Whether the dialogs of this app may be read at all.
    public static func mayRead(_ bundle: String) -> Bool { Choice(app: bundle, text: "Go on?", names: ["Cancel", "OK"]) != nil }
}

extension Talk {
    /// Whether the words ask it to ask before every step in the place in front, or to stop that.
    public static func strict(_ text: String) -> Bool? {
        var text = text
        return text.withUTF8 { [1: true, 2: false][fd_strict($0.baseAddress, $0.count)] }
    }
}

/// The site that a browser shows.
public enum Site {
    /// The host of the page around `control`, or of the first page in the window. Pages without a
    /// host are called by their scheme. Nil is a browser that does not tell, or no browser: a mail
    /// app shows pages too, and there "this app" is the app.
    static func name(of app: NSRunningApplication, around control: AXUIElement?) -> String? {
        var bundle = app.bundleIdentifier ?? ""
        guard bundle.withUTF8({ fd_browser($0.baseAddress, $0.count) }) else { return nil }
        return shown(by: app.processIdentifier, around: control)
    }

    static func shown(by pid: pid_t, around control: AXUIElement?) -> String? {
        var page: AXUIElement?
        var current = control
        for _ in 0..<60 {
            guard let element = current else { break }
            // A page can have others inside, and the outer one is in the address bar.
            if AX.text(element, kAXRoleAttribute) == "AXWebArea" { page = element }
            current = AX.element(element, kAXParentAttribute)
        }
        return (page ?? AX.window(of: AX.app(pid)).flatMap(first)).flatMap(host)
    }

    public static func name(of app: NSRunningApplication) -> String? {
        name(of: app, around: AX.element(AX.app(app.processIdentifier), kAXFocusedUIElementAttribute))
    }

    private static func first(in window: AXUIElement) -> AXUIElement? {
        var line = [window], visits = 0
        let deadline = Date().addingTimeInterval(0.2)
        while !line.isEmpty, visits < 400, Date() < deadline {
            let element = line.removeFirst()
            visits += 1
            if AX.text(element, kAXRoleAttribute) == "AXWebArea" { return element }
            line += AX.elements(element, kAXChildrenAttribute)
        }
        return nil
    }

    private static func host(of page: AXUIElement) -> String? {
        guard let url = AX.get(page, kAXURLAttribute) as? URL, let scheme = url.scheme?.lowercased() else { return nil }
        guard ["http", "https"].contains(scheme) else { return scheme + ":" }
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Tells when something may have come up in one app, or gone. It sleeps until the app says so.
@MainActor
public final class Stir {
    public var onStir: (() -> Void)?
    private var observer: AXObserver?
    private var pid: pid_t?
    /// An app that hangs keeps only this queue waiting.
    private let queue = DispatchQueue(label: "co.velofy.fastdive.stir", qos: .utility)

    public init() {}

    deinit { if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) } }

    /// Watches this app and no other. Nil is none.
    public func follow(_ new: pid_t?) {
        guard new != pid else { return }
        pid = new
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        guard let new else { return }
        let called: AXObserverCallback = { _, _, _, me in
            guard let me else { return }
            MainActor.assumeIsolated { Unmanaged<Stir>.fromOpaque(me).takeUnretainedValue().onStir?() }
        }
        var made: AXObserver?
        guard AXObserverCreate(new, called, &made) == .success, let made else { return }
        observer = made
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        nonisolated(unsafe) let (watch, me) = (made, Unmanaged.passUnretained(self).toOpaque())
        queue.async {
            let app = AX.app(new)
            for what in [kAXWindowCreatedNotification, kAXSheetCreatedNotification, kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification] {
                AXObserverAddNotification(watch, app, what as CFString, me)
            }
        }
    }
}
