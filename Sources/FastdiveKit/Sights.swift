import AppKit

/// What is on the screen besides the front window. Both ask another app, which can take a moment.
public enum Sights {
    /// Where the clock of the menu bar is, in the coordinates of events: the last thing on the right
    /// that is wider than an icon.
    public static func clock() -> CGRect? {
        ["com.apple.MenuBarAgent", "com.apple.controlcenter"].flatMap(NSRunningApplication.runningApplications).compactMap { app in
            AX.element(AX.app(app.processIdentifier), "AXExtrasMenuBar")
                .map { AX.elements($0, kAXChildrenAttribute).compactMap(AX.frame).filter { $0.width > 40 && $0.height > 10 } }?
                .max { $0.maxX < $1.maxX }
        }.first
    }

    /// Whether the window that somebody works in fills the whole screen, as a film or slides do.
    public static func isFull(_ app: NSRunningApplication?) -> Bool {
        guard let app, let window = AX.window(of: AX.app(app.processIdentifier)) else { return false }
        return AX.get(window, "AXFullScreen") as? Bool ?? false
    }
}
