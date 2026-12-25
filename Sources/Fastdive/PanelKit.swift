import SwiftUI

/// The parts that every section of the control panel is made of.

/// Rows that belong together, with a title over them and a note under them.
struct PanelGroup<Content: View>: View {
    let title: String
    let note: String
    @ViewBuilder let content: Content

    init(_ title: String = "", note: String = "", @ViewBuilder content: () -> Content) {
        (self.title, self.note, self.content) = (title, note, content())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty { Text(title).font(.system(size: 13, weight: .semibold, design: .rounded)) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().padding(.leading, 14) }
                        row
                    }
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !note.isEmpty { PanelNote(note) }
        }
    }
}

/// A name, a few words about it, and its control at the right.
struct PanelRow<Control: View>: View {
    let name: String
    let more: String
    @ViewBuilder let control: Control

    init(_ name: String, _ more: String = "", @ViewBuilder control: () -> Control) {
        (self.name, self.more, self.control) = (name, more, control())
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium, design: .rounded))
                if !more.isEmpty { PanelNote(more) }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            control.fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// A row with a switch.
struct PanelSwitch: View {
    let name: String
    let more: String
    @Binding var on: Bool

    init(_ name: String, _ more: String = "", on: Binding<Bool>) { (self.name, self.more, _on) = (name, more, on) }

    var body: some View {
        PanelRow(name, more) { Toggle(name, isOn: $on).toggleStyle(.switch).labelsHidden().controlSize(.small) }
    }
}

struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
