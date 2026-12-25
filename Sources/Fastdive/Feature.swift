import AppKit
import Observation

/// A part of the app that stands by itself. It hooks into `Dive` when it is made, and says what the
/// person can do with it.
@MainActor
protocol Feature: AnyObject {
    /// Its lines, for the menu and for the control panel.
    var offers: [Offer] { get }
    /// The app is ready for the person: its permissions are there.
    func begin()
    /// Its settings go back to how they came. What the person made or connected stays.
    func reset()
}

extension Feature {
    var offers: [Offer] { [] }
    func begin() {}
    func reset() {}
    func add(to menu: NSMenu) { offers.forEach { $0.add(to: menu) } }
}

/// Something that a part of the app offers. It is written once, and stands in the menu and in the
/// control panel.
@MainActor
struct Offer: Identifiable {
    enum Kind {
        /// It only says something.
        case says
        case does(() -> Void)
        /// A switch, and what turns it to the other side.
        case turns(Bool, () -> Void)
        /// One of these, which are switches of which one is on.
        case picks([Offer])
        /// What belongs together.
        case holds([Offer])
        case gap
    }

    enum Place { case both, menu, panel }

    let name: String
    let kind: Kind
    /// What the panel says about it.
    var more = ""
    /// How things stand, under its name.
    var state = ""
    /// The word on its button, or in a choice.
    var short = "Open"
    var place = Place.both
    /// It is about what Fastdive may do, so it stands in that section.
    var isSafety = false
    var isOff = false
    /// Names can be the same.
    var key = ""
    nonisolated var id: String { key.isEmpty ? name : key }

    init(_ name: String, _ kind: Kind = .says) { (self.name, self.kind) = (name, kind) }

    /// Stands where a list is empty, with what to say for the first one.
    init(none say: String) {
        self.init(say)
        (short, more) = ("None Yet", say)
    }

    static var gap: Offer { Offer("", .gap) }

    /// The same with other words.
    func with(_ change: (inout Offer) -> Void) -> Offer {
        var new = self
        change(&new)
        return new
    }

    func add(to menu: NSMenu) {
        guard place != .panel else { return }
        let item: NSMenuItem
        switch kind {
        case .gap: return menu.addItem(.separator())
        case .picks(let all): return all.forEach { $0.add(to: menu) }
        case .says:
            // A long text has no room in a menu.
            item = NSMenuItem(title: name.count > 60 ? "\(name.prefix(59))…" : name, action: nil, keyEquivalent: "")
            if !more.isEmpty && more != name || name.count > 60 { item.toolTip = more.isEmpty ? name : more }
        case .does(let does): item = MenuLine(name, does)
        case .turns(let on, let turn): item = MenuLine(name, on: on, turn)
        case .holds(let all):
            item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            let own = NSMenu()
            own.autoenablesItems = false
            all.forEach { $0.add(to: own) }
            if !own.items.isEmpty { item.submenu = own }
        }
        item.isEnabled = !isOff && (item.action != nil || item.hasSubmenu)
        if !state.isEmpty { item.subtitle = state }
        menu.addItem(item)
    }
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

/// A property that the control panel can watch, in a class where nothing else is watched.
@MainActor
@propertyWrapper
struct Live<Value> {
    private let box: LiveBox<Value>

    init(wrappedValue: Value) { box = LiveBox(wrappedValue) }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }
}

@MainActor
@Observable
private final class LiveBox<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
