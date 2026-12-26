import FastdiveKit
import SwiftUI

/// How it sounds. To look at a company opens a page of its own, and changes nothing yet.
struct VoicePane: View {
    let dive: Dive
    var speaks = Speaks.own

    var body: some View {
        Group { if let other = speaks.looking { page(other) } else { home } }
            .buttonStyle(PanelButtons())
            .onAppear { speaks.look() }
    }

    // MARK: The one in use

    @ViewBuilder private var home: some View {
        PanelGroup {
            now
            if speaks.lacksPack { PanelRow("Its voice", "\(speaks.pack.megabytes) MB, once") { PackControl(speaks: speaks) } }
            PanelSwitch("Speak Its Answers", "It’s silent by itself in calls.", on: Binding { dive.aloud } set: {
                dive.aloud = $0
                if $0 { speaks.fetch() }
            })
        }
        if !speaks.lacksKey, !speaks.lacksPack {
            VStack(alignment: .leading, spacing: 18) {
                SidePicker(speaks: speaks).controlSize(.large)
                list(speaks.voices(speaks.side))
            }
            // Voices of the person’s own that have no label.
            if speaks.side != nil, case let others = speaks.voices(nil), !others.isEmpty { list(others, "Others") }
        }
        PanelGroup("Other Voices") {
            // Without a key, the way to its own voice stands above already.
            ForEach(Tongue.allCases.filter { $0 != speaks.tongue && !($0 == .natural && speaks.lacksKey) }, id: \.self) { other in
                if other == .natural {
                    PanelRow(other.called, "Free, and it stays on this Mac.") { Button("Use It") { speaks.speak(with: .natural) } }
                } else {
                    Button { speaks.look(at: other) } label: {
                        PanelRow(other.called) {
                            HStack(spacing: 8) {
                                PanelNote(speaks.ready.contains(other) ? "Ready" : "Needs a key")
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainReach())
                    .accessibilityHint("Opens it, and changes nothing yet")
                }
            }
        }
        PanelGroup(note: speaks.tongue.goes) {
            if speaks.tongue == .natural, !speaks.lacksPack { PanelRow("On This Mac", "\(speaks.pack.megabytes) MB") { PackControl(speaks: speaks) } }
            if speaks.tongue.needsKey, !speaks.lacksKey { keyRow }
        }
    }

    /// Who speaks now, to hear at once. Or what is missing, with the way out beside it.
    private var now: some View {
        let (name, more) = speaks.tongue.parts(of: speaks.voices.first { $0.id == speaks.voice }?.name ?? "")
        let silent = speaks.lacksKey || speaks.lacksPack
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                if silent {
                    Image(systemName: "speaker.slash.fill").font(.system(size: 16)).frame(width: 44, height: 44).background(Color.ink.opacity(0.07), in: .circle).accessibilityHidden(true)
                } else {
                    PlayButton(name: name, large: true) { speaks.play() }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(silent ? speaks.tongue.called : name).font(.system(size: 19, weight: .semibold, design: .rounded))
                    PanelNote(silent || speaks.trouble != nil ? speaks.state : [more, speaks.tongue.called].filter { !$0.isEmpty }.joined(separator: ", from "))
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            if speaks.lacksKey {
                Button("Use Fastdive’s Own Voice") { speaks.speak(with: .natural) }.buttonStyle(MainButton())
                KeyField(speaks: speaks)
            }
        }
        .padding(.vertical, 16)
    }

    private func list(_ voices: [(id: String, name: String)], _ title: String = "") -> some View {
        PanelGroup(title) {
            ForEach(voices, id: \.id) { VoiceRow(speaks: speaks, id: $0.id, name: $0.name) }
        }
    }

    // MARK: Another one

    /// A company to look at. Only its button changes who speaks, or a key that works.
    @ViewBuilder private func page(_ other: Tongue) -> some View {
        if speaks.ready.contains(other) {
            PanelGroup { keyRow }
            Button("Speak with \(other.name)") { speaks.speak(with: other) }.buttonStyle(MainButton())
        } else {
            PanelGroup(note: "Until its key works, Fastdive keeps the voice that it has.") { KeyField(speaks: speaks).padding(.vertical, 16) }
        }
    }

    private var keyRow: some View {
        PanelRow("Your Key", speaks.hasOwnKey ? "In your keychain." : "The one that Fastdive thinks with.") { if speaks.hasOwnKey { Button("Remove") { speaks.removeKey() } } }
    }
}

private extension Tongue {
    /// Its name in a sentence.
    var called: String { self == .natural ? "Fastdive’s Own" : name }
}

/// A voice to pick or to hear.
private struct VoiceRow: View {
    let speaks: Speaks
    let id: String, name: String

    var body: some View {
        let (name, more) = speaks.tongue.parts(of: name)
        let chosen = speaks.voice == id
        HStack(spacing: 12) {
            PlayButton(name: name) { speaks.play(id) }
            Button { speaks.picked = id } label: {
                PanelRow(name) {
                    HStack(spacing: 12) {
                        PanelNote(more)
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.fastdive).opacity(chosen ? 1 : 0)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainReach())
            .accessibilityLabel(more.isEmpty ? name : "\(name), \(more)")
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

/// A round button that lets one hear a voice.
private struct PlayButton: View {
    let name: String
    var large = false
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            Image(systemName: "play.fill")
                .font(.system(size: large ? 16 : 9))
                .offset(x: large ? 1.5 : 0.5)
                .foregroundStyle(large ? Color.paper : .ink)
                .frame(width: large ? 44 : 26, height: large ? 44 : 26)
                .background(Color.ink.opacity(large ? 1 : 0.07), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(PlainReach())
        .help("Play")
        .accessibilityLabel("Play \(name)")
    }
}
