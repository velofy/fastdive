import AppKit
import ApplicationServices
import ScreenCaptureKit

/// What no picture of the screen shows: passwords, and what macOS puts on top of the work, such as
/// a notification or a call. All places are in the coordinates of events.
enum Cover {
    /// The same control is an equal reference each time that macOS gives it.
    struct Control: Hashable {
        let element: AXUIElement
        static func == (a: Control, b: Control) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    typealias Places = [Control: CGRect]

    // MARK: Paint

    /// Points around a place that are painted too: the edge of a field is outside of what it says.
    static let margin: CGFloat = 6
    /// What the picture shows where it leaves something out.
    static let grey = CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)

    /// The image with these places black. `area` is the part of the screen that it shows. Without an
    /// answer there must be no picture.
    static func paint(_ image: CGImage, of area: CGRect, over places: [CGRect]) -> CGImage? {
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard area.width > 0, area.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(grey)
        c.fill(whole)
        c.draw(image, in: whole)
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        let across = whole.width / area.width, down = whole.height / area.height
        for place in places where !place.isNull && !place.isInfinite {
            // Whole pixels, so that nothing shines through at an edge. A picture counts from its top, and a context from its bottom.
            let left = ((place.minX - margin - area.minX) * across).rounded(.down), right = ((place.maxX + margin - area.minX) * across).rounded(.up)
            let top = ((place.minY - margin - area.minY) * down).rounded(.down), bottom = ((place.maxY + margin - area.minY) * down).rounded(.up)
            c.fill(CGRect(x: left, y: whole.height - bottom, width: right - left, height: bottom - top).intersection(whole))
        }
        return c.makeImage()
    }

    // MARK: Passwords

    static let secret = "AXSecureTextField"

    /// What kind of field this is. One that shows its password in plain letters, as many pages do after
    /// a click on an eye, is no secret to macOS any more. Its name still says what is in it.
    static func sub(_ role: String, _ sub: String, _ name: String) -> String {
        if sub == secret || role == secret { return secret }
        guard role == kAXTextFieldRole, sub.isEmpty || sub == "AXUnknown" else { return sub }
        let words = name.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
        let names = ["password", "passwords", "passcode", "passphrase", "passwort", "kennwort", "contraseña", "senha", "पासवर्ड", "密码", "密碼", "パスワード", "비밀번호"]
        let others = ["email", "mail", "user", "username", "search", "find", "filter", "hint", "site", "website"]
        guard words.count < 6, words.contains(where: names.contains) || name.lowercased().contains("mot de passe") else { return sub }
        return words.contains(where: others.contains) ? sub : secret
    }

    /// Where these are right now. What is gone has no place.
    static func places(_ all: some Sequence<Control>) -> Places {
        var out = Places()
        for one in all {
            if let at = AX.frame(one.element), at.width > 0, at.height > 0 { out[one] = at }
        }
        return out
    }

    /// Whether the app of this field is the one that shows at its place.
    static func isOnTop(_ field: Control, _ at: CGRect) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(at.midX), Float(at.midY), &hit) == .success, let hit else { return true }
        var (above, app) = (pid_t(0), pid_t(0))
        AXUIElementGetPid(hit, &above)
        AXUIElementGetPid(field.element, &app)
        return above == app || above == ProcessInfo.processInfo.processIdentifier
    }

    /// The password fields in the windows beside the one that is read, as far as they can be seen.
    /// `only` is for a picture with nothing but the windows of that app.
    static func secrets(beside window: AXUIElement?, of app: pid_t, on display: CGRect, hide: [String], only: Bool) async -> Places {
        let panes = Pane.all(hide: hide)
        // A window that another one covers shows nothing.
        let seen = panes.indices.filter { i in
            panes[i].at.intersects(display) && (!only || panes[i].app == app) && !panes[..<i].contains { $0.at.contains(panes[i].at.intersection(display)) }
        }
        let until = Date() + 0.2
        return await withTaskGroup(of: Places.self) { group in
            for pid in Set(seen.map { panes[$0].app }) {
                group.addTask {
                    let element = AX.app(pid)
                    // Nobody waits for the app behind.
                    AXUIElementSetMessagingTimeout(element, 0.1)
                    var found = Places()
                    for other in AX.elements(element, kAXWindowsAttribute) where window.map({ !CFEqual($0, other) }) ?? true {
                        guard Date() < until, let at = AX.frame(other), let i = seen.first(where: { panes[$0].app == pid && panes[$0].fits(at) }) else { continue }
                        let above = panes[..<i].map(\.at)
                        for (control, place) in secrets(in: other, clip: at.intersection(display), until: until) where !above.contains(where: { $0.contains(place) }) {
                            found[control] = place
                        }
                    }
                    return found
                }
            }
            return await group.reduce(into: Places()) { $0.merge($1) { $1 } }
        }
    }

    private static let wanted = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                 "AXPlaceholderValue", kAXChildrenAttribute] as CFArray

    /// The password fields inside of an element. It reads less than the list does, so it gets further.
    static func secrets(in element: AXUIElement, clip: CGRect, until: Date) -> Places {
        var found = Places()
        var left = 1500
        func look(_ element: AXUIElement, _ depth: Int, _ deeper: Bool = true) {
            guard left > 0, depth < 60, Date() < until else { return }
            left -= 1
            let v = AX.many(element, wanted)
            guard v.count == 8 else { return }
            let role = v[0] as? String ?? ""
            var place = CGRect.null
            if let p = AX.point(v[2]), let s = AX.size(v[3]), s.width > 0, s.height > 0 { place = CGRect(origin: p, size: s) }
            if !place.isNull, !place.intersects(clip) { return }
            let name = [4, 5, 6].lazy.compactMap { v[$0] as? String }.first { !$0.isEmpty } ?? ""
            if !place.isNull, sub(role, v[1] as? String ?? "", name) == secret { found[Control(element: element)] = place }
            guard deeper else { return }
            // A browser finds the fields of a page by itself, however long the page is.
            if role == "AXWebArea", let fields = fields(of: element) { return fields.forEach { look($0, depth + 1, false) } }
            (v[7] as? [AXUIElement] ?? []).forEach { look($0, depth + 1) }
        }
        look(element, 0)
        return found
    }

    private static func fields(of page: AXUIElement) -> [AXUIElement]? {
        let what: [String: Any] = ["AXSearchKey": "AXTextFieldSearchKey", "AXDirection": "AXDirectionNext", "AXResultsLimit": 80]
        var found: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(page, "AXUIElementsForSearchPredicate" as CFString, what as CFDictionary, &found) == .success else { return nil }
        return found as? [AXUIElement]
    }

    // MARK: What pops up

    /// Parts of macOS that come up over the work by themselves: notifications, calls, AirDrop, Siri, and
    /// the names and passwords that a browser offers to fill in.
    private static let popping = [
        "com.apple.notificationcenterui", "com.apple.facetime.notification", "com.apple.facetime.facetimenotification", "com.apple.facetime.ftconversationservice", "com.apple.sharing.airdropui",
        "com.apple.bluetoothuiservice", "com.apple.rapportuiagent", "com.apple.siri", "com.apple.campo", "com.apple.safariplatformsupport.helper",
    ]

    static func popsUp(_ bundle: String) -> Bool {
        let bundle = bundle.lowercased()
        return popping.contains { bundle.hasPrefix($0) }
    }

    /// Whether these windows belong to the app in front. Its panels to open and save files come from a
    /// helper of macOS, which has the name of the app in brackets.
    static func belongs(_ bundle: String, _ name: String, _ pid: pid_t, to app: (pid: pid_t, name: String)) -> Bool {
        pid == app.pid || (bundle.hasPrefix("com.apple.appkit.xpc.") && !app.name.isEmpty && name.hasSuffix("(\(app.name))"))
    }

    /// A window on the screen.
    struct Pane {
        let app: pid_t
        let at: CGRect

        /// A window that moves keeps its size.
        func fits(_ other: CGRect) -> Bool { abs(at.width - other.width) < 3 && abs(at.height - other.height) < 3 }

        private static var info: [[String: Any]] { CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] }

        private init?(_ w: [String: Any]) {
            guard let app = w[kCGWindowOwnerPID as String] as? pid_t, let box = w[kCGWindowBounds as String] as? NSDictionary, let at = CGRect(dictionaryRepresentation: box) else { return nil }
            (self.app, self.at) = (app, at)
        }

        /// The ordinary windows of the picture, with the one in front first.
        static func all(hide: [String]) -> [Pane] {
            let own = ProcessInfo.processInfo.processIdentifier
            var hidden: [pid_t: Bool] = [own: true]
            return info.compactMap { w in
                guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowAlpha as String] as? Double ?? 0 == 1, let pane = Pane(w) else { return nil }
                if hidden[pane.app] == nil { hidden[pane.app] = NSRunningApplication(processIdentifier: pane.app)?.bundleIdentifier.map { hide.contains($0) || popsUp($0) } ?? false }
                return hidden[pane.app] == true ? nil : pane
            }
        }

        /// The apps that have a window on the screen, of any kind.
        static var apps: Set<pid_t> { Set(info.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }) }
    }
}
