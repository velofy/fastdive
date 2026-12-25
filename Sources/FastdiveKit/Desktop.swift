import AppKit
import ApplicationServices

/// A control of some app. The same one is an equal value each time that macOS names it.
public struct Thing: Hashable, @unchecked Sendable {
    let ref: CFTypeRef
    public init(_ ref: CFTypeRef) { self.ref = ref }
    public static func == (a: Thing, b: Thing) -> Bool { CFEqual(a.ref, b.ref) }
    public func hash(into hasher: inout Hasher) { hasher.combine(CFHash(ref)) }
}

/// A control, and where it was. Places are those of events: they count from the top left of the first display.
public struct Anchor: Sendable {
    public var thing: Thing
    public var role: String
    public var name: String
    public var frame: CGRect

    public init(thing: Thing, role: String, name: String = "", frame: CGRect) {
        (self.thing, self.role, self.name, self.frame) = (thing, role, name, frame)
    }

    /// Only holds other things, or is all of a page.
    public var holds: Bool { [kAXWindowRole, kAXScrollAreaRole, "AXWebArea", kAXSplitGroupRole, kAXApplicationRole].contains(role) }
}

/// What the last look at the screen found. Claude's places come from it.
public struct Seen: Sendable {
    /// Which look it was.
    public var look: Int
    public var pid: pid_t
    public var window: Thing?
    public var title: String
    public var spots: [Anchor]

    public init(look: Int, pid: pid_t, window: Thing?, title: String, spots: [Anchor]) {
        (self.look, self.pid, self.window, self.title, self.spots) = (look, pid, window, title, spots)
    }
}

/// A window on the screen.
public struct Pane: Sendable, Equatable {
    public var id: CGWindowID
    public var pid: pid_t
    public var frame: CGRect
    public var layer: Int
    public var title: String

    public init(id: CGWindowID, pid: pid_t, frame: CGRect, layer: Int = 0, title: String = "") {
        (self.id, self.pid, self.frame, self.layer, self.title) = (id, pid, frame, layer, title)
    }
}

public enum Whereabouts: Sendable, Equatable {
    case at(CGRect)
    /// It is not there any more, or not shown.
    case gone
    /// The app does not answer now.
    case silent
}

/// What the drawings lie on. A test plays it.
public protocol Desktop: AnyObject, Sendable {
    var seen: Seen? { get }
    /// The windows on the screen that are not Fastdive's own, the front one first.
    func panes() -> [Pane]
    /// Whether a window is closed, and not only away from the screen.
    func isClosed(_ pane: CGWindowID, _ window: Thing?) -> Bool
    func place(of thing: Thing) -> Whereabouts
    /// What holds a thing, the innermost first and without the window.
    func around(_ thing: Thing) -> [Anchor]
    /// The control at a point of an app with a few that it is in, and the page there.
    func hits(_ point: CGPoint, in pid: pid_t) -> [Anchor]
    func page(at point: CGPoint, in pid: pid_t) -> Thing?
    func title(of window: Thing) -> String
    /// Tells when a window of these apps moves or changes. No apps ends it.
    func listen(to pids: Set<pid_t>, _ wake: @escaping @Sendable () -> Void)
}

/// The real one. It asks the apps, which can take a moment, so it is never used on the main thread.
public final class RealDesktop: Desktop, @unchecked Sendable {
    private let eyes: Eyes
    private var ears: [pid_t: Ear] = [:]
    private static let frame = [kAXPositionAttribute, kAXSizeAttribute] as CFArray

    public init(_ eyes: Eyes) { self.eyes = eyes }

    public var seen: Seen? { eyes.seen }

    public func panes() -> [Pane] {
        let own = getpid()
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return all.compactMap { w in
            guard let id = w[kCGWindowNumber] as? CGWindowID, let pid = w[kCGWindowOwnerPID] as? pid_t, pid != own, w[kCGWindowAlpha] as? Double ?? 1 > 0.1,
                  let bounds = w[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Pane(id: id, pid: pid, frame: frame, layer: w[kCGWindowLayer] as? Int ?? 0, title: w[kCGWindowName] as? String ?? "")
        }
    }

    public func isClosed(_ pane: CGWindowID, _ window: Thing?) -> Bool {
        let known = CGWindowListCopyWindowInfo([.optionIncludingWindow], pane) as? [Any] ?? []
        // Some apps keep a closed window for later, but not as a control.
        return known.isEmpty || window.map { place(of: $0) == .gone } ?? false
    }

    private func element(_ thing: Thing) -> AXUIElement {
        let element = thing.ref as! AXUIElement
        // An app that hangs holds up the others too.
        AXUIElementSetMessagingTimeout(element, 0.4)
        return element
    }

    public func place(of thing: Thing) -> Whereabouts {
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element(thing), Self.frame, [], &values)
        if error == .invalidUIElement { return .gone }
        guard error == .success, let v = values as? [CFTypeRef], v.count == 2 else { return .silent }
        guard let p = AX.point(v[0]), let s = AX.size(v[1]) else {
            // The answer can come for a control that has just gone, with an error in place of its frame.
            var one: CFTypeRef?
            return AXUIElementCopyAttributeValue(element(thing), kAXPositionAttribute as CFString, &one) == .invalidUIElement ? .gone : .silent
        }
        return s.width > 0 && s.height > 0 ? .at(CGRect(origin: p, size: s)) : .gone
    }

    public func around(_ thing: Thing) -> [Anchor] {
        var (out, at) = ([Anchor](), element(thing))
        while out.count < 120, let next = AX.element(at, kAXParentAttribute) {
            let role = AX.text(next, kAXRoleAttribute)
            if role == kAXWindowRole || role == kAXApplicationRole { break }
            out.append(Anchor(thing: Thing(next), role: role, frame: .null))
            at = next
        }
        return out
    }

    private func deepest(_ point: CGPoint, _ pid: pid_t) -> AXUIElement? {
        var hit: AXUIElement?
        return AXUIElementCopyElementAtPosition(AX.app(pid), Float(point.x), Float(point.y), &hit) == .success ? hit : nil
    }

    public func hits(_ point: CGPoint, in pid: pid_t) -> [Anchor] {
        var (out, at) = ([Anchor](), deepest(point, pid))
        while out.count < 4, let hit = at, let frame = AX.frame(hit) {
            out.append(Anchor(thing: Thing(hit), role: AX.text(hit, kAXRoleAttribute), name: AX.name(hit), frame: frame))
            at = AX.element(hit, kAXParentAttribute)
        }
        return out
    }

    public func page(at point: CGPoint, in pid: pid_t) -> Thing? {
        guard let hit = deepest(point, pid) else { return nil }
        let page = "AXWebArea"
        // A page can hold others, and the outermost one is the tab's.
        return around(Thing(hit)).last { $0.role == page }?.thing ?? (AX.text(hit, kAXRoleAttribute) == page ? Thing(hit) : nil)
    }

    public func title(of window: Thing) -> String { AX.text(element(window), kAXTitleAttribute) }

    // MARK: Notifications

    private final class Ear: @unchecked Sendable {
        let observer: AXObserver, wake: @Sendable () -> Void
        init(_ observer: AXObserver, _ wake: @escaping @Sendable () -> Void) { (self.observer, self.wake) = (observer, wake) }
    }

    public func listen(to pids: Set<pid_t>, _ wake: @escaping @Sendable () -> Void) {
        for (pid, ear) in ears where !pids.contains(pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ear.observer), .commonModes)
            ears[pid] = nil
            // The main thread may be hearing it right now.
            DispatchQueue.main.async { withExtendedLifetime(ear) {} }
        }
        for pid in pids where ears[pid] == nil {
            var observer: AXObserver?
            let made = AXObserverCreate(pid, { _, _, _, me in Unmanaged<Ear>.fromOpaque(me!).takeUnretainedValue().wake() }, &observer)
            guard made == .success, let observer else { continue }
            let ear = Ear(observer, wake), app = AX.app(pid)
            for what in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXFocusedWindowChangedNotification, kAXTitleChangedNotification] {
                AXObserverAddNotification(observer, app, what as CFString, Unmanaged.passUnretained(ear).toOpaque())
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            ears[pid] = ear
        }
    }
}
