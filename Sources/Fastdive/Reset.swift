import FastdiveKit
import Foundation

/// Puts the settings back to how they came, also what the person wrote about how they want things done. What the person made or connected stays: keys,
/// an address of their own and its key, the history, routines, the phone line, and the lines in the
/// settings of their coding agents.
@MainActor
enum Reset {
    /// What it does, for the question before it.
    static let words = "All switches, the pace, the microphone, the voice, the models, the places where it always asks and your instructions go back to how they came, and it thinks with Claude Code again. Your keys, your history, your routines, your phone line and your coding agents stay as they are."

    static func all(_ dive: Dive, _ setup: Setup, _ features: [Feature], _ login: Login, store: UserDefaults = .standard, voice: @MainActor () -> Void = { Speaks.own.speak(with: .natural) }) {
        (dive.always, dive.formal, dive.aloud) = (true, false, true)
        (dive.careful, dive.show, dive.hearsYes, dive.narrow) = (false, false, true, false)
        dive.pace = .balanced
        Microphone.chosen = nil
        dive.voice.choose()
        features.forEach { $0.reset() }
        login.on = false

        let model = Brain.code.pick
        // An address without its model would be of no use.
        clear(store) { $0.hasPrefix("model.") && $0 != "model.other" }
        // It asks again before a job goes to another company.
        clear(store) { $0.hasPrefix("jobsTo.") }
        if dive.brain != .code { setup.think(with: .code) } else if Brain.code.pick != model { dive.reconnect() }
        // Whether the person wants the download is no choice of a voice.
        clear(store) { $0.hasPrefix("voice.") && $0 != "voice.natural.off" }
        voice()
    }

    private static func clear(_ store: UserDefaults, _ which: (String) -> Bool) {
        store.dictionaryRepresentation().keys.filter(which).forEach(store.removeObject)
    }
}
