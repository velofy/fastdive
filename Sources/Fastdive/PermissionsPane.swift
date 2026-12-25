import FastdiveKit
import SwiftUI

/// What macOS lets it do.
struct PermissionsPane: View {
    let dive: Dive
    let setup: Setup

    var body: some View {
        PanelGroup(note: setup.ears && setup.hands && setup.eyes ? "You can take each one back in System Settings."
            : "If one is on in System Settings and still missing here, remove Fastdive from that list with the minus button, then allow it again.") {
            row("Microphone", "To hear its name and what you say. The sound stays on this Mac.", setup.ears, "Microphone") {
                Button("Allow") { Voice.askToListen() }
            }
            row("Accessibility", "To read the controls, move the pointer and type.", setup.hands, "Accessibility") {
                Button("Allow") { Rights.askForHands() }
            }
            row("Screen Recording", setup.askedForEyes && !setup.eyes ? "Turn it on for Fastdive, then reopen Fastdive." : "To see what is on the screen when you ask.", setup.eyes, "ScreenCapture") {
                if setup.askedForEyes { Button("Reopen") { setup.reopen() } } else { Button("Allow") { setup.allowEyes() } }
            }
        }
    }

    /// What is there already can be changed only in System Settings.
    private func row(_ name: String, _ more: String, _ on: Bool, _ page: String, @ViewBuilder ask: () -> some View) -> some View {
        PanelRow(name, more, done: on) { if on { Button("Change…") { Rights.open("Privacy_\(page)") } } else { ask() } }
    }
}
