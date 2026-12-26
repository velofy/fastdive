import FastdiveKit
import SwiftUI

/// What it asks before it acts.
struct SafetyPane: View {
    @Bindable var dive: Dive
    var features: [Feature] = []

    var body: some View {
        PanelGroup("Before It Acts", note: "No list of risky buttons is complete, so watch it work. Escape always stops it.") {
            PanelRow("Sending, Paying, Deleting", "It always asks you first. Nothing can turn this off.") {
                Label("Always", systemImage: "lock.fill").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            }
            PanelSwitch("Ask Before Every Action", "Also before a step that you can undo.", on: $dive.careful)
            PanelSwitch("Only Show Me How", "It points at the next thing to press, and leaves the pressing to you.", on: $dive.show)
            PanelSwitch("Take a Spoken Yes", "It can’t tell voices apart, so somebody next to you can say it too. Off, only a click says yes.", on: $dive.hearsYes)
        }
        PanelGroup("While It Works") {
            PanelChoice("Pace", "Calm rests after each step, so you can follow. Fast is as quick as apps can take. You can also say “work faster” or “slow down so I can follow”.",
                        Pace.allCases.map { ($0, $0.name) }, now: $dive.pace)
        }
        PanelGroup("What It Sees") {
            PanelSwitch("Show It Only the App in Front", "Everything else in the picture that it gets is grey.", on: $dive.narrow)
        }
        OfferGroups(features: features, isSafety: true)
        PanelNote("Only your own hand works in Fastdive’s windows. It can’t click or type in them itself, whatever a page or a model tells it.").padding(.horizontal, 2)
    }
}
