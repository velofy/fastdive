import AppKit

/// Fastdive's own windows, where only the person's hand works. Its settings are in them: whether it
/// asks, and where the picture of the screen goes. A page or a model could tell it to change those,
/// and it does not see its own windows in a picture, so it would not even know what it clicks.
@MainActor
public enum Own {
    /// Its icon in the menu bar. The menu under it is one of its own places too.
    public static var icon: () -> NSWindow? = { nil }
    private static var monitor: Any?

    /// Keeps every click and key of its own hand out of its own windows, whatever is in front by then.
    public static func guardWindows() {
        guard monitor == nil else { return }
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .keyDown, .keyUp]
        monitor = NSEvent.addLocalMonitorForEvents(matching: kinds) { isOwnHand($0) ? nil : $0 }
    }

    /// Whether its own hand made this event, and not the person.
    static func isOwnHand(_ event: NSEvent) -> Bool { event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Hands.tag }

    /// Whether a click there would hit one of its own windows. The place is one of events, which count from the top.
    static func isHit(at place: CGPoint) -> Bool {
        // The menu bar lies over the icons in it.
        if let icon = icon(), icon.isVisible, icon.frame.contains(corner(place)) { return true }
        return app(at: place) == getpid()
    }

    /// The app whose window would get a click there. It is nil if that is not certain.
    static func app(at place: CGPoint) -> pid_t? {
        var number = 0
        // Its drawings and the mascot lie over everything, and let every click through.
        for _ in 0..<20 {
            number = NSWindow.windowNumber(at: corner(place), belowWindowWithWindowNumber: number)
            guard number > 0 else { return nil }
            if let own = NSApp?.window(withWindowNumber: number) {
                if !own.ignoresMouseEvents { return getpid() }
            } else {
                // A menu that hangs open is no window of the app, but it belongs to it.
                let window = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first
                return window?[kCGWindowOwnerPID as String] as? pid_t
            }
        }
        return nil
    }

    /// Windows count from the bottom.
    private static func corner(_ place: CGPoint) -> NSPoint { NSPoint(x: place.x, y: (NSScreen.screens.first?.frame.height ?? 0) - place.y) }

    /// Whether the keys go to one of its own windows, or to its own menu.
    static var hasKeys: Bool { NSApp?.keyWindow != nil || RunLoop.main.currentMode == .eventTracking }
}
