import FastdiveKit
import SwiftUI

/// When and with what it listens.
struct ListeningPane: View {
    @Bindable var dive: Dive
    var microphones = Microphones()

    var body: some View {
        PanelGroup {
            PanelSwitch("Always Listen", "Say “Fastdive” and what you want. Off, it hears you only after the shortcut.", on: $dive.always)
            PanelSwitch("Focus Mode", "For rooms with other people. Then everything needs its name, also “stop” and “yes”.", on: $dive.formal)
            PanelRow("Shortcut to Talk", "Press it and talk, or hold it while you talk.") { PanelKeys(keys: ["⌃", "⌥", "D"], name: "Control-Option-D") }
        }
        PanelGroup("Microphone", note: "The ear closes while the screen is locked or asleep. macOS shows an orange dot for as long as it’s open.") {
            PanelChoice("Listens With", "Automatic takes the one in your Mac.", choices, now: Binding { microphones.chosen } set: { microphones.choose($0, for: dive.voice) })
            PanelRow("Right Now", now) { if dive.voice.open { Loudness(voice: dive.voice) } }
        }
        .onAppear { microphones.look() }
    }

    private var choices: [(value: String?, name: String)] { [(nil, "Automatic")] + microphones.all.map { ($0.id, $0.name) } }

    private var now: String {
        let voice = dive.voice
        if let problem = voice.problem { return problem }
        guard voice.open else { return Voice.allowed ? "The ear is closed." : "It may not use the microphone yet. See Permissions." }
        let name = microphones.all.first { $0.id == voice.using }?.name
        return name.map { "It hears you through \($0)." } ?? "The ear is open."
    }
}

/// How loud somebody speaks, to see that it hears them.
private struct Loudness: View {
    let voice: Voice

    var body: some View {
        let level = voice.live ? voice.level : 0
        HStack(spacing: 3) {
            ForEach(0..<9) { i in
                Capsule().fill(level * 9 > Double(i) + 0.2 ? AnyShapeStyle(Color.fastdive) : AnyShapeStyle(.primary.opacity(0.12))).frame(width: 4, height: 14)
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}
