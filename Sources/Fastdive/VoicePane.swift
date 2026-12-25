import FastdiveKit
import SwiftUI

/// How it sounds.
struct VoicePane: View {
    let dive: Dive
    var speaks = Speaks.own

    var body: some View {
        SidePicker(speaks: speaks).controlSize(.extraLarge).onAppear { speaks.look() }
        if speaks.lacksKey || speaks.lacksPack || speaks.trouble != nil { PanelNote(speaks.state) }
        list(speaks.voices(speaks.side))
        // Voices of the person’s own that have no label.
        if speaks.side != nil, case let others = speaks.voices(nil), !others.isEmpty { list(others, "Others") }
        PanelGroup(note: speaks.tongue.goes) {
            PanelRow("Voice from") {
                Picker("Voice from", selection: Binding { speaks.tongue } set: { speaks.speak(with: $0) }) {
                    ForEach(Tongue.allCases, id: \.self) { Text($0.name) }
                }
                .labelsHidden()
            }
            if !speaks.tongue.needsKey {
                PanelRow(speaks.lacksPack ? "Download" : "On this Mac", "\(speaks.pack.megabytes) MB") { PackControl(speaks: speaks) }
            } else if speaks.lacksKey {
                KeyField(speaks: speaks).padding(.horizontal, 14).padding(.vertical, 11)
            } else if speaks.entry == speaks.tongue.own {
                PanelRow("Your key", "In your keychain") { Button("Remove") { speaks.removeKey() } }
            } else {
                PanelRow("Your key", "The one that Fastdive thinks with") {}
            }
        }
        PanelGroup {
            PanelSwitch("Speak its answers", "It’s silent by itself in calls.", on: Binding { dive.aloud } set: {
                dive.aloud = $0
                if $0 { speaks.fetch() }
            })
        }
    }

    private func list(_ voices: [(id: String, name: String)], _ title: String = "") -> some View {
        PanelGroup(title) {
            ForEach(voices, id: \.id) { VoiceRow(speaks: speaks, id: $0.id, name: $0.name) }
        }
    }
}

/// A voice to pick or to hear.
private struct VoiceRow: View {
    let speaks: Speaks
    let id: String, name: String

    var body: some View {
        let (name, more) = speaks.tongue.parts(of: name)
        let chosen = speaks.voice == id
        HStack(spacing: 0) {
            Button { speaks.picked = id } label: {
                PanelRow(name) {
                    HStack(spacing: 12) {
                        PanelNote(more)
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.fastdive).opacity(chosen ? 1 : 0)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(more.isEmpty ? name : "\(name), \(more)")
            .accessibilityAddTraits(chosen ? .isSelected : [])
            Button("Play \(name)", systemImage: "play.fill") { speaks.play(id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Play")
                .disabled(speaks.lacksKey || speaks.lacksPack)
                .padding(.trailing, 14)
        }
    }
}
