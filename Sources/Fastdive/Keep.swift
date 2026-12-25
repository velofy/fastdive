import AppKit
import FastdiveKit
import SwiftUI

/// Keeps drawings as pictures, when the person asks for it.
@MainActor
final class Keep: Feature {
    private let dive: Dive
    /// What Fastdive said with the drawings that it made then.
    private var said: [(ids: Set<Int>, text: String)] = []
    private var known: Set<Int> = []
    /// What it did last: when that was, whether it drew, and whether it asked something.
    private var last = (at: Date.distantPast, drew: false, asked: false)
    private var busy = false

    // A test plays these.
    var folder = URL.picturesDirectory.appending(path: "Fastdive")
    var board = NSPasteboard.general
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Shows the picture for a moment. A click opens it.
    var offer: (Shot, CGRect, @escaping () -> Void) -> Void = { [card = Card()] in card.show($0, on: $1, open: $2) }
    /// Seconds since a key was pressed.
    var typed = { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) }
    var shoot: (Ink, [String]) async -> Shot? = { ink, hide in
        guard let paper = ink.paper else { return nil }
        let drawn = ink.drawings.filter { ink.ties.shows($0.id) }, corner = ink.display.origin
        // Their bounds have some room around the ink.
        let marks = drawn.map { ink.ties.bounds(of: $0).insetBy(dx: 10, dy: 10).offsetBy(dx: corner.x, dy: corner.y) }
        let windows = drawn.map { ink.ties.panes[$0.id] }
        let one = windows.allSatisfy { $0 != nil && $0?.id == windows[0]?.id }
        return await Shot.take(window: one ? windows.first??.frame : nil, marks: marks, on: ink.display, paper: CGWindowID(paper.windowNumber), hide: hide)
    }

    init(_ dive: Dive) {
        self.dive = dive
        dive.takers.append { [unowned self] in take($0) }
        dive.onNote.append { [unowned self] in
            guard case .done(let text, _) = $0 else { return }
            last = (Date(), dive.drawn, text.hasSuffix("?"))
            let ids = Set(dive.ink.drawings.map(\.id)), new = ids.subtracting(known)
            known = ids
            said.removeAll { $0.ids.isDisjoint(with: ids) }
            // Other answers have no business in a picture that may go to somebody.
            if dive.drawn, !new.isEmpty, !text.isEmpty { said.append((new, dive.shown(text))) }
        }
        dive.ink.onKeep = { [unowned self] in keep() }
    }

    var offers: [Offer] {
        var all: [Offer] = []
        if !dive.ink.isEmpty, dive.ink.ties.seen { all.append(Offer("Keep the Drawing", .does { [unowned self] in keep() }).with { ($0.more, $0.short) = ("What is on the screen now, as a picture.", "Keep") }) }
        if FileManager.default.fileExists(atPath: folder.path) { all.append(Offer("Kept Drawings", .does { [unowned self] in open(folder) }).with { $0.more = "In Pictures. Say “keep the drawing” to add one." }) }
        return all
    }

    /// Takes a request that is about keeping a drawing. When it could mean something else, Claude gets it.
    private func take(_ text: String) -> Bool {
        let wish = Name.wish(text), drawn = !dive.ink.isEmpty, seen = dive.ink.ties.seen
        let hindi = Talk.isHindi(text) || text.lowercased().contains("rakh") || text.unicodeScalars.contains { (0x900...0x97f).contains($0.value) }
        switch wish {
        case .none: return false
        case .kept:
            show(hindi)
            return true
        case .drawing, .copy: guard drawn else { return false }
        // It may be the answer to something else that Fastdive asked.
        case .this: guard drawn, seen, last.drew || !last.asked else { return false }
        // Mostly that is the document in front, above all when the person has just typed in it.
        case .it: guard drawn, seen, last.drew, Date().timeIntervalSince(last.at) < min(60, typed()) else { return false }
        }
        guard seen else {
            dive.finish(hindi ? "अभी drawing screen पर नहीं है। पहले उसकी window खोलो।" : "The drawing isn’t on the screen right now. Open its window first.", ok: false)
            return true
        }
        keep(copying: wish == .copy, hindi)
        return true
    }

    private func show(_ hindi: Bool) {
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return dive.finish(hindi ? "अभी कुछ रखा नहीं है। Drawing के साथ बोलो, drawing रख लो।" : "Nothing yet. When I’ve drawn something, say: keep the drawing.")
        }
        open(folder)
        dive.finish("")
    }

    /// Takes the picture once the pen is done.
    func keep(copying: Bool = false, _ hindi: Bool = false) {
        guard !busy, !dive.ink.isEmpty, let hide = dive.hide else { return dive.finish("I can’t do that right now.", ok: false) }
        busy = true
        let pane = dive.ink.drawings.last.flatMap { dive.ink.ties.panes[$0.id] }, app = pane.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
        // The title of a window that may not be in a picture is not for a file name either.
        let names = hide.contains(app?.bundleIdentifier ?? "") ? [] : [pane?.title, app?.localizedName].compactMap { $0 }
        let title = names.first { !FileName.safe($0).isEmpty } ?? "Drawing"
        Task {
            defer { busy = false }
            if dive.ink.left > 0 { try? await Task.sleep(for: .seconds(min(dive.ink.left + 0.1, 8))) }
            guard let shot = await shoot(dive.ink, hide) else {
                return dive.finish(hindi ? "Picture नहीं ले पाया।" : "I couldn’t take the picture. Look at Permissions in the Control Panel.", ok: false)
            }
            if copying {
                guard let data = shot.png() else { return dive.finish("I couldn’t copy it.", ok: false) }
                board.clearContents()
                board.setData(data, forType: .png)
                return dive.finish(hindi ? "Copy कर लिया।" : "Copied. You can paste it now.")
            }
            let (folder, words) = (folder, words)
            let file = await Task.detached { () -> URL? in
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = FileName.free(for: title, at: Date(), in: folder)
                guard let data = shot.png(words: words), (try? data.write(to: file, options: .withoutOverwriting)) != nil else { return nil }
                return file
            }.value
            guard let file else { return dive.finish(hindi ? "Save नहीं कर पाया।" : "I couldn’t save it in your Pictures.", ok: false) }
            offer(shot, dive.ink.display) { self.open(file) }
            dive.finish(hindi ? "Pictures में रख लिया।" : "Kept it in your Pictures.")
        }
    }

    /// What Fastdive said and wrote with the drawings that are still there, for the search.
    var words: String {
        let ids = Set(dive.ink.drawings.map(\.id)), notes = dive.ink.ties.texts.sorted { $0.key < $1.key }.map(\.value)
        let all = said.filter { !$0.ids.isDisjoint(with: ids) }.map(\.text) + notes.map { $0.replacingOccurrences(of: "\n", with: " ") }
        return String(all.joined(separator: "\n").prefix(1900))
    }
}

/// The X that wipes the drawings, and a word to keep them.
struct DrawingButtons: View {
    static let width: CGFloat = 104
    let ink: Ink
    let wipe: () -> Void

    var body: some View {
        HStack(spacing: -2) {
            CrossView(wipe: wipe)
            Button { ink.onKeep?() } label: {
                Text("Keep")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 24)
                    .background(Color(cgColor: Arrow.ink), in: .capsule)
                    .overlay(Capsule().stroke(.white.opacity(0.3), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Keep the drawing as a picture")
        }
        .frame(width: Self.width, height: CrossView.size, alignment: .leading)
    }
}

/// Shows a kept picture for a few seconds, above the place where the mascot rests. A click opens it.
@MainActor
final class Card {
    private lazy var panel = Panel(clicks: true)
    private var going: Task<Void, Never>?

    func show(_ shot: Shot, on display: CGRect, open: @escaping () -> Void) {
        let screen = NSScreen.screens.first { Stage.flip($0.frame) == display } ?? NSScreen.main
        guard let room = screen?.visibleFrame else { return }
        let size = CardView.size(of: shot.image)
        let view = FirstClick(rootView: CardView(image: shot.image, size: size, stays: { [weak self] in $0 ? self?.going?.cancel() : self?.leave(after: 2) }) { [weak self] in
            open()
            self?.leave(after: 0)
        })
        panel.contentView = view
        let (width, height) = (size.width + CardView.room * 2, size.height + CardView.room * 2)
        panel.setFrame(NSRect(x: room.maxX - width + CardView.room - 20, y: room.minY + 76 - CardView.room, width: width, height: height), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        leave(after: 6)
    }

    private func leave(after seconds: Double) {
        going?.cancel()
        going = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                panel.animator().alphaValue = 0
            }, completionHandler: nil)
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled else { return panel.alphaValue = 1 }
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }
}

/// Whether the card has come up, and whether the pointer is on it.
@MainActor
@Observable
final class CardState {
    var here = false
    var near = false
}

struct CardView: View {
    /// Around the card, for its shadow.
    static let room: CGFloat = 30
    let image: CGImage
    let size: CGSize
    /// The pointer is on it, or has left it.
    var stays: (Bool) -> Void = { _ in }
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var still
    var state = CardState()

    /// The picture in a frame of six points, never larger than a small card.
    static func size(of image: CGImage) -> CGSize {
        let (w, h) = (CGFloat(image.width), CGFloat(image.height)), scale = min(220 / w, 150 / h)
        return CGSize(width: max(w * scale, 60) + 12, height: max(h * scale, 44) + 12)
    }

    var body: some View {
        Button(action: open) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width - 12, height: size.height - 12)
                .overlay { if state.near { Color.black.opacity(0.3) } }
                .overlay {
                    if state.near {
                        Text("Open")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color(cgColor: Arrow.ink))
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(.white, in: .capsule)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(6)
                .background(Color(cgColor: Arrow.ink), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("The kept drawing")
        .accessibilityHint("Opens it")
        .onHover {
            state.near = $0
            stays($0)
        }
        .scaleEffect(state.here || still ? 1 : 0.9, anchor: .bottomTrailing)
        .opacity(state.here ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: state.near)
        .onAppear { withAnimation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.25)) { state.here = true } }
        .padding(Self.room)
    }
}
