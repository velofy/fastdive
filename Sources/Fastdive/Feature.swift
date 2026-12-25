import AppKit

/// A part of the app that stands by itself. It hooks into `Dive` when it is made, and has lines of
/// its own in the menu.
@MainActor
protocol Feature: AnyObject {
    func add(to menu: NSMenu)
    /// The app is ready for the person: its permissions are there.
    func begin()
}

extension Feature {
    func add(to menu: NSMenu) {}
    func begin() {}
}

/// A line of a menu that does something.
final class MenuLine: NSMenuItem {
    private let does: () -> Void

    init(_ title: String, on: Bool = false, _ does: @escaping () -> Void) {
        self.does = does
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("Menu lines are made in code") }

    @objc private func go() { does() }
}
