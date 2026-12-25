import FastdiveKit
import SwiftUI

/// The person's own phone line. It is connected in a window of its own.
struct PhonePane: View {
    @Bindable var phone: Phone
    let open: () -> Void

    var body: some View {
        if phone.ready {
            PanelGroup(note: "It asks you for a yes by text before it sends, pays or deletes. The Mac has to be on and unlocked.") {
                PanelSwitch("Answer My Phone Line", phone.texts, on: $phone.wanted)
                PanelRow("FaceTime Calls", phone.faceTime)
                PanelRow("Your Line", "Connect or remove it, and set up calls.") { Button("Open…", action: open) }
            }
        } else {
            PanelGroup(note: "Lines come from Chert, a separate paid service with a free trial.") {
                PanelRow("No Line Yet", "It takes a project ID, a key and your own number.") { Button("Set Up…", action: open) }
            }
        }
    }
}

extension Phone {
    /// How it is with texts, in words.
    var texts: String {
        switch state {
        case .off: "The line is off."
        case .checking: "Connecting…"
        case .on: "On. Text your line from \(phone)."
        case .wrong(let why): why
        }
    }

    /// How it is with calls.
    var faceTime: String {
        switch calls.state {
        case .none: calls.isSetUp ? "The line is off." : "This needs Node, and opens Terminal once to sign in."
        case .starting: "Connecting…"
        case .on: "On. FaceTime your line."
        case .wrong(let why): why
        }
    }
}
