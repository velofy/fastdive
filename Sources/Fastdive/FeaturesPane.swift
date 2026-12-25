import SwiftUI

/// What the parts of the app offer. The same lines stand in the menu.
struct FeaturesPane: View {
    let features: [Feature]

    var body: some View { OfferGroups(features: features, isSafety: false) }
}

/// The offers of all features for one section, as rows and groups.
struct OfferGroups: View {
    let features: [Feature]
    let isSafety: Bool

    var body: some View {
        // Some of it changes outside of the app, such as a folder, the settings of an agent, or the time.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let all = features.flatMap(\.offers).filter { $0.place != .menu && $0.isSafety == isSafety }
            let rows = all.filter { if case .holds = $0.kind { false } else { true } }
            VStack(alignment: .leading, spacing: 26) {
                if !rows.isEmpty { PanelGroup { ForEach(rows) { OfferRow(offer: $0) } } }
                ForEach(all) { group in
                    if case .holds(let inner) = group.kind {
                        PanelGroup(group.name, note: group.more) { ForEach(inner.filter { !$0.isGap && $0.place != .menu }) { OfferRow(offer: $0) } }
                    }
                }
            }
        }
    }
}

private extension Offer {
    var isGap: Bool { if case .gap = kind { true } else { false } }
    /// The name without the dots that say that a window comes. The button has them.
    var title: String { name.hasSuffix("…") ? String(name.dropLast()) : name }
}

private struct OfferRow: View {
    let offer: Offer

    var body: some View {
        let more = [offer.state, offer.more].filter { !$0.isEmpty }.joined(separator: ". ")
        Group {
            switch offer.kind {
            case .gap: EmptyView()
            case .says: PanelRow(offer.name == offer.more ? offer.short : offer.name, more)
            case .does(let does): PanelRow(offer.title, more) { Button(offer.name.hasSuffix("…") ? "\(offer.short)…" : offer.short, action: does).accessibilityLabel("\(offer.short) \(offer.title)") }
            case .turns(let on, let turn): PanelSwitch(offer.name, more, on: Binding { on } set: { if $0 != on { turn() } })
            case .picks(let all):
                PanelChoice(offer.name, more, all.enumerated().map { ($0, $1.short) }, now: Binding { all.firstIndex(where: \.isOn) ?? -1 } set: { all[$0].turn() })
            case .holds(let all):
                PanelRow(offer.name, more) { if !all.isEmpty { OfferMenu(name: offer.name, all: all) } }
            }
        }
        .disabled(offer.isOff)
    }
}

private extension Offer {
    var isOn: Bool { if case .turns(true, _) = kind { true } else { false } }
    func turn() { if case .turns(_, let turn) = kind { turn() } }
}

/// What one can do with one thing of a list, such as a routine.
private struct OfferMenu: View {
    let name: String
    let all: [Offer]

    var body: some View {
        Menu {
            Group {
                ForEach(Array(all.enumerated()), id: \.offset) { _, offer in
                    switch offer.kind {
                    case .gap: Divider()
                    case .does(let does): Button(offer.name, action: does)
                    case .turns(let on, let turn): Toggle(offer.name, isOn: Binding { on } set: { _ in turn() })
                    default: Text(offer.name)
                    }
                }
            }
            // The style of the rows is not for a menu.
            .buttonStyle(.automatic)
            .toggleStyle(.automatic)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 26, height: 22).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .accessibilityLabel("More for \(name)")
    }
}
