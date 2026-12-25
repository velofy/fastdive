import FastdiveKit
import SwiftUI

/// The parts that every section of the control panel is made of.

extension Color {
    /// The one colour of the control panel, which is that of the mascot.
    static let fastdive = Color(red: 0.96, green: 0.36, blue: 0.2)
}

/// The name of a section, and in a few words what it is about.
struct PanelHead: View {
    let title: String
    let line: String

    init(_ title: String, _ line: String = "") { (self.title, self.line) = (title, line) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 22, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
            if !line.isEmpty {
                Text(line).font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 2)
    }
}

/// Rows that belong together, with a title over them and a note under them.
struct PanelGroup<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: Content

    init(_ title: String = "", note: String = "", @ViewBuilder content: () -> Content) {
        (self.title, self.note, self.content) = (title, note, content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !title.isEmpty {
                Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)).padding(.leading, 2).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().padding(.horizontal, 14) }
                        row
                    }
                }
            }
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !note.isEmpty { PanelNote(note).padding(.horizontal, 2) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A name, a few words about it, and its control at the right.
struct PanelRow<Control: View>: View {
    let name: String
    let more: String
    /// Whether a thing is there, as a sign before its name.
    let done: Bool?
    /// The control says the name itself, so VoiceOver reads it only once.
    fileprivate var told = false
    @ViewBuilder let control: Control

    init(_ name: String, _ more: String = "", done: Bool? = nil, @ViewBuilder control: () -> Control) {
        (self.name, self.more, self.done, self.control) = (name, more, done, control())
    }

    var body: some View {
        HStack(spacing: 12) {
            if let done {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium, design: .rounded))
                if !more.isEmpty { PanelNote(more) }
            }
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            .accessibilityValue(done == nil ? "" : done == true ? "On" : "Off")
            .accessibilityHidden(told)
            Spacer(minLength: 12)
            // Colour is for what is on. A row of orange buttons would only shout.
            control.fixedSize().buttonStyle(PanelButtons()).toggleStyle(PanelToggle()).tint(nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 44)
    }
}

extension PanelRow where Control == EmptyView {
    /// A row that only says something.
    init(_ name: String, _ more: String = "", done: Bool? = nil) { self.init(name, more, done: done) {} }
}

/// A row with a switch.
struct PanelSwitch: View {
    let name: String
    let more: String
    @Binding var on: Bool

    init(_ name: String, _ more: String = "", on: Binding<Bool>) { (self.name, self.more, _on) = (name, more, on) }

    var body: some View {
        var row = PanelRow(name, more) { Toggle(name, isOn: $on).labelsHidden().accessibilityHint(more) }
        row.told = true
        return row
    }
}

/// A row with a choice of a few things. The arrow keys go through them.
struct PanelChoice<Value: Hashable>: View {
    let name: String
    let more: String
    let all: [(value: Value, name: String)]
    @Binding var now: Value

    init(_ name: String, _ more: String = "", _ all: [(value: Value, name: String)], now: Binding<Value>) {
        (self.name, self.more, self.all, _now) = (name, more, all, now)
    }

    var body: some View {
        var row = PanelRow(name, more) {
            Picker(name, selection: $now) { ForEach(all, id: \.value) { Text($0.name).tag($0.value) } }
                .labelsHidden()
                .frame(maxWidth: 230)
                .accessibilityHint(more)
                .reach([.upArrow, .downArrow]) { key in
                    guard let i = all.firstIndex(where: { $0.value == now }) else { return }
                    let to = i + (key == .upArrow ? -1 : 1)
                    if all.indices.contains(to) { now = all[to].value }
                }
        }
        row.told = true
        return row
    }
}

struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Keys as they are on the keyboard.
struct PanelKeys: View {
    let keys: [String]
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(minWidth: 26, minHeight: 24)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 1))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(name)
    }
}

// MARK: By keyboard

/// Whether the person moves with the keys. Only then the place where they are has a ring.
@MainActor
@Observable
final class Keys {
    static let own = Keys()
    var move = false
}

/// macOS lets Tab reach buttons and switches only when somebody turned that on. Here it always does.
private struct Reach: ViewModifier {
    let keys: Set<KeyEquivalent>
    let does: (KeyEquivalent) -> Void
    @FocusState private var here: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .focusable(false)
            .focusable(isEnabled)
            .focused($here)
            .focusEffectDisabled()
            .onKeyPress(keys: keys) {
                does($0.key)
                return .handled
            }
            .overlay {
                if here, Keys.own.move { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.fastdive.opacity(0.65), lineWidth: 2.5).padding(-3) }
            }
    }
}

extension View {
    /// Tab gets here, and these keys do something.
    func reach(_ keys: Set<KeyEquivalent>, _ does: @escaping (KeyEquivalent) -> Void) -> some View { modifier(Reach(keys: keys, does: does)) }
}

/// The buttons of the rows.
struct PanelButtons: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(.bordered).tint(nil).reach([.space, .return]) { _ in configuration.trigger() }
    }
}

private struct PanelToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).controlSize(.mini).tint(.fastdive).reach([.space]) { _ in configuration.isOn.toggle() }
    }
}
